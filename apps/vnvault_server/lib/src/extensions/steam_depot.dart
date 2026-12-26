import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../builds/safe_fs.dart';

typedef DepotProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required bool includeParentEnvironment,
});

typedef _PosixKillNative = Int32 Function(Int32 pid, Int32 sig);
typedef _PosixKillDart = int Function(int pid, int sig);

/// Optional Steam depot helper backed by an operator-supplied
/// `DEPOT_DOWNLOADER_BIN` executable (an operator-trusted, non-daemonizing CLI
/// tool; process-group teardown cleans up normal foreground wrapper/child
/// processes on cancel, timeout, or quota limit). Credentials are written only
/// to process stdin from memory (wiped in `finally`) and never placed on argv
/// or disk.
final class SteamDepotDownloader {
  SteamDepotDownloader({
    required this.executable,
    this.environment,
    this.maxFiles = defaultMaxFiles,
    this.maxBytes = defaultMaxBytes,
    DepotProcessStarter? startProcess,
  }) : _startProcess = startProcess ?? _defaultStartProcess;

  static const defaultMaxFiles = 20000;
  static const defaultMaxBytes = 32 << 30;

  final String executable;
  final Map<String, String>? environment;
  final int maxFiles;
  final int maxBytes;
  final DepotProcessStarter _startProcess;

  static final appIdPattern = RegExp(r'^[1-9]\d{0,9}$');
  static final _safeCred = RegExp(r'^[\x21-\x7e]{1,4096}$');
  static const _allowedEnv = ['PATH', 'LANG', 'HOME', 'TMPDIR'];
  static const _sigKill = 9;
  static final _PosixKillDart? _posixKill = _loadPosixKill();

  static _PosixKillDart? _loadPosixKill() {
    if (!Platform.isLinux) return null;
    try {
      return DynamicLibrary.process()
          .lookupFunction<_PosixKillNative, _PosixKillDart>('kill');
    } on ArgumentError {
      return null;
    } on UnsupportedError {
      return null;
    }
  }

  static Future<String?> _setsidPath() async {
    if (!Platform.isLinux) return null;
    if (await File('/usr/bin/setsid').exists()) return '/usr/bin/setsid';
    if (await File('/bin/setsid').exists()) return '/bin/setsid';
    return null;
  }

  static Future<Process> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    required bool includeParentEnvironment,
  }) async {
    if (Platform.isLinux) {
      final setsid = await _setsidPath();
      if (setsid == null || _posixKill == null) {
        throw StateError('Process-group isolation unavailable on Linux');
      }
      return Process.start(
        setsid,
        ['--', executable, ...arguments],
        environment: environment,
        includeParentEnvironment: includeParentEnvironment,
      );
    }
    return Process.start(
      executable,
      arguments,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
    );
  }

  static void _killProcessTree(Process process, {required bool processGroup}) {
    final pid = process.pid;
    final canSignalGroup =
        processGroup && Platform.isLinux && pid > 1 && pid <= 0x7fffffff;
    final killedLeader = process.kill(ProcessSignal.sigkill);
    if (canSignalGroup && killedLeader) {
      _posixKill?.call(-pid, _sigKill);
    }
  }

  static SteamDepotDownloader? fromEnvironment([Map<String, String>? env]) {
    final source = env ?? Platform.environment;
    final bin = source['DEPOT_DOWNLOADER_BIN']?.trim() ?? '';
    if (bin.isEmpty) return null;
    return SteamDepotDownloader(executable: bin, environment: source);
  }

  static Map<String, String> scrubbedEnvironment([
    Map<String, String>? source,
  ]) {
    final env = source ?? Platform.environment;
    return {
      for (final key in _allowedEnv)
        if (env[key] case final String value when value.isNotEmpty) key: value,
    };
  }

  static List<String> buildArguments({
    required String appId,
    required String outputDirectory,
  }) {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    return ['-app', appId, '-dir', outputDirectory];
  }

  static Future<void> validateExecutable(String executable) async {
    if (executable.isEmpty || !path.isAbsolute(executable)) {
      throw StateError('DEPOT_DOWNLOADER_BIN must be an absolute path');
    }
    if (await FileSystemEntity.type(executable, followLinks: false) !=
        FileSystemEntityType.file) {
      throw StateError('DepotDownloader executable is unavailable');
    }
  }

  Future<File> download({
    required String appId,
    required String username,
    required String token,
    required Directory stage,
    bool Function()? cancelled,
    Duration timeout = const Duration(hours: 4),
  }) async {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    if (!_safeCred.hasMatch(username) || !_safeCred.hasMatch(token)) {
      throw const FormatException('Invalid Steam credential');
    }
    await validateExecutable(executable);

    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    checkCancelled();
    final useProcessGroup =
        Platform.isLinux && _startProcess == _defaultStartProcess;
    if (useProcessGroup &&
        (await _setsidPath() == null || _posixKill == null)) {
      throw StateError('Process-group isolation unavailable on Linux');
    }
    final folder = await stage.createTemp('steam-');
    final outDir = await Directory(path.join(folder.path, 'depot')).create();
    final pending = File(path.join(folder.path, 'pending.part'));
    final credBytes = Uint8List.fromList(utf8.encode('$username\n$token\n'));
    File? finalFile;
    Process? process;
    var killSent = false;
    Timer? watcher;
    Future<void>? inFlight;
    var stopped = false;
    var wasCancelled = false;
    var wasTimedOut = false;
    var wasOverLimit = false;
    var processExited = false;

    Future<void> stopWatcher() async {
      stopped = true;
      watcher?.cancel();
      watcher = null;
      final active = inFlight;
      if (active != null) {
        await active;
      }
    }

    try {
      checkCancelled();
      final args = buildArguments(appId: appId, outputDirectory: outDir.path);
      final env = scrubbedEnvironment(environment);
      process = await _startProcess(
        executable,
        args,
        environment: env,
        includeParentEnvironment: false,
      );

      final child = process;
      final outDrain = child.stdout.drain<void>();
      final errDrain = child.stderr.drain<void>();
      unawaited(child.stdin.done.then<void>((_) {}, onError: (Object _) {}));

      try {
        child.stdin.add(credBytes);
        await child.stdin.flush();
        await child.stdin.close();
      } on IOException {
        // The helper may exit early before consuming stdin.
      } finally {
        credBytes.fillRange(0, credBytes.length, 0);
      }

      void triggerKill(Process target) {
        if (processExited || killSent) return;
        killSent = true;
        _killProcessTree(target, processGroup: useProcessGroup);
      }

      final elapsed = Stopwatch()..start();
      watcher = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (processExited || wasCancelled || wasTimedOut || wasOverLimit) {
          return;
        }
        if (cancelled?.call() == true) {
          wasCancelled = true;
          triggerKill(child);
          return;
        }
        if (elapsed.elapsed >= timeout) {
          wasTimedOut = true;
          triggerKill(child);
          return;
        }
        if (inFlight != null || stopped) return;
        inFlight = () async {
          try {
            final usage = await measureDirectory(outDir.path);
            if (stopped ||
                processExited ||
                wasCancelled ||
                wasTimedOut ||
                wasOverLimit) {
              return;
            }
            if (usage.unreadable ||
                usage.bytes > maxBytes ||
                usage.count > maxFiles) {
              wasOverLimit = true;
              triggerKill(child);
            }
          } on FileSystemException {
            // Ignore transient disappearance during teardown.
          } finally {
            inFlight = null;
          }
        }();
      });

      final exitCode = await child.exitCode;
      processExited = true;
      process = null;
      await stopWatcher();
      await Future.wait([outDrain, errDrain])
          .timeout(const Duration(seconds: 5), onTimeout: () => const []);
      if (wasCancelled) throw StateError('Download cancelled');
      if (wasTimedOut) throw TimeoutException('Steam depot download timed out');
      if (wasOverLimit) throw StateError('Steam depot exceeded limit');
      checkCancelled();
      if (exitCode != 0) {
        throw StateError('Steam depot download failed');
      }

      final entries = await _collectFiles(
        outDir,
        maxFiles: maxFiles,
        maxBytes: maxBytes,
        checkCancelled: checkCancelled,
      );
      if (entries.isEmpty) {
        throw StateError('Steam depot produced no files');
      }
      if (entries.length == 1) {
        await File(entries.single.path).rename(pending.path);
      } else {
        await _zipFilesCancellable(
          entries,
          pending.path,
          cancelled: cancelled,
          remaining: timeout - elapsed.elapsed,
        );
      }
      checkCancelled();

      await restoreOwnerPermissions(outDir.path);
      if (await outDir.exists()) {
        await outDir.delete(recursive: true);
      }

      checkCancelled();
      final digest = await sha256
          .bind(
            pending.openRead().map((chunk) {
              checkCancelled();
              return chunk;
            }),
          )
          .single;
      final computed = digest.toString();
      checkCancelled();
      final target = File(path.join(folder.path, computed));
      finalFile = await pending.rename(target.path);
      return finalFile;
    } catch (_) {
      await stopWatcher();
      if (process != null && !processExited) {
        if (!killSent) {
          killSent = true;
          _killProcessTree(process, processGroup: useProcessGroup);
        }
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -9,
        );
        processExited = true;
        process = null;
      }
      if (finalFile != null && await finalFile.exists()) {
        await finalFile.delete();
      }
      if (await pending.exists()) await pending.delete();
      await restoreOwnerPermissions(outDir.path);
      if (await outDir.exists()) await outDir.delete(recursive: true);
      if (await folder.exists()) await folder.delete();
      rethrow;
    } finally {
      await stopWatcher();
      credBytes.fillRange(0, credBytes.length, 0);
    }
  }

  static Future<void> _zipFilesCancellable(
    List<({String path, String relative})> entries,
    String destinationPath, {
    bool Function()? cancelled,
    required Duration remaining,
  }) async {
    if (remaining <= Duration.zero) {
      throw TimeoutException('Steam depot download timed out');
    }
    final port = ReceivePort();
    final errors = ReceivePort();
    final exited = ReceivePort();
    final done = Completer<void>();
    final exitCompleter = Completer<void>();
    Isolate? worker;
    SendPort? control;
    Timer? guard;
    Timer? killGrace;
    var stopping = false;
    void requestStop(Object error) {
      if (stopping || done.isCompleted) return;
      stopping = true;
      final channel = control;
      if (channel == null) {
        worker?.kill(priority: Isolate.immediate);
        done.completeError(error);
        return;
      }
      channel.send('stop');
      killGrace = Timer(const Duration(seconds: 2), () {
        if (!done.isCompleted) {
          worker?.kill(priority: Isolate.immediate);
          done.completeError(error);
        }
      });
    }

    try {
      exited.listen((_) {
        if (!exitCompleter.isCompleted) {
          exitCompleter.complete();
        }
      });
      port.listen((message) {
        if (message is SendPort) {
          control = message;
          return;
        }
        if (done.isCompleted) return;
        if (message == 'ok') {
          done.complete();
        } else if (message == 'cancelled') {
          done.completeError(StateError('Download cancelled'));
        } else {
          done.completeError(StateError('Steam depot packaging failed'));
        }
      });
      errors.listen((_) {
        if (!done.isCompleted) {
          done.completeError(StateError('Steam depot packaging failed'));
        }
      });
      worker = await Isolate.spawn(
        _zipIsolateEntry,
        (port.sendPort, entries, destinationPath),
        onError: errors.sendPort,
        onExit: exited.sendPort,
      );
      final elapsed = Stopwatch()..start();
      guard = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (stopping || done.isCompleted) return;
        if (cancelled?.call() == true) {
          requestStop(StateError('Download cancelled'));
        } else if (elapsed.elapsed >= remaining) {
          requestStop(TimeoutException('Steam depot download timed out'));
        }
      });
      await done.future;
    } finally {
      guard?.cancel();
      killGrace?.cancel();
      if (worker != null && !exitCompleter.isCompleted) {
        worker.kill(priority: Isolate.immediate);
        await exitCompleter.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      }
      port.close();
      errors.close();
      exited.close();
    }
  }

  static Future<void> _zipIsolateEntry(
    (SendPort, List<({String path, String relative})>, String) args,
  ) async {
    final (port, entries, destinationPath) = args;
    final control = ReceivePort();
    var stop = false;
    final sub = control.listen((_) => stop = true);
    port.send(control.sendPort);
    final encoder = ZipFileEncoder();
    var created = false;
    var status = 'err';
    try {
      encoder.create(destinationPath);
      created = true;
      var cancelled = false;
      for (final entry in entries) {
        await Future<void>.delayed(Duration.zero);
        if (stop) {
          cancelled = true;
          break;
        }
        encoder.addFileSync(File(entry.path), entry.relative);
      }
      if (cancelled) {
        status = 'cancelled';
      } else {
        encoder.closeSync();
        created = false;
        status = 'ok';
      }
    } catch (_) {
      status = 'err';
    } finally {
      if (created) {
        try {
          encoder.closeSync();
        } catch (_) {
          // Best-effort descriptor release on failure/cancel.
        }
      }
      await sub.cancel();
      control.close();
      port.send(status);
    }
  }

  static Future<List<({String path, String relative})>> _collectFiles(
    Directory root, {
    required int maxFiles,
    required int maxBytes,
    required void Function() checkCancelled,
  }) async {
    final files = <({String path, String relative})>[];
    var totalBytes = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      checkCancelled();
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw StateError('Unexpected symlink in Steam depot output');
      }
      if (type == FileSystemEntityType.directory) continue;
      if (type != FileSystemEntityType.file || entity is! File) {
        throw StateError('Unexpected entry in Steam depot output');
      }
      if (files.length >= maxFiles) {
        throw StateError('Steam depot exceeded file count limit');
      }
      final stat = await FileStat.stat(entity.path);
      if (stat.type != FileSystemEntityType.file || stat.size < 0) {
        throw StateError('Unexpected entry in Steam depot output');
      }
      if (stat.size > maxBytes - totalBytes) {
        throw StateError('Steam depot exceeded size limit');
      }
      totalBytes += stat.size;
      final relative = path
          .relative(entity.path, from: root.path)
          .split(path.separator)
          .join('/');
      files.add((path: entity.path, relative: relative));
    }
    files.sort((a, b) => a.relative.compareTo(b.relative));
    return files;
  }
}
