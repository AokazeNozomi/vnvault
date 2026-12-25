import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

typedef DepotProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required bool includeParentEnvironment,
});

/// Optional Steam depot helper backed by an operator-supplied
/// `DEPOT_DOWNLOADER_BIN` executable. Credentials are written only to process
/// stdin from memory (wiped in `finally`) and never placed on argv or disk.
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

  static String? _setsidPath() {
    if (!Platform.isLinux) return null;
    if (File('/usr/bin/setsid').existsSync()) return '/usr/bin/setsid';
    if (File('/bin/setsid').existsSync()) return '/bin/setsid';
    return null;
  }

  static String? _killPath() {
    if (!Platform.isLinux) return null;
    if (File('/usr/bin/kill').existsSync()) return '/usr/bin/kill';
    if (File('/bin/kill').existsSync()) return '/bin/kill';
    return null;
  }

  static Future<Process> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    required bool includeParentEnvironment,
  }) {
    final setsid = _setsidPath();
    if (setsid != null && _killPath() != null) {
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

  static Future<void> _killProcessTree(
    Process process, {
    required bool processGroup,
  }) async {
    if (processGroup && Platform.isLinux && process.pid > 1) {
      final killBin = _killPath();
      if (killBin != null) {
        try {
          await Process.run(
            killBin,
            ['-s', 'KILL', '--', '-${process.pid}'],
            environment: const {'LC_ALL': 'C'},
            includeParentEnvironment: false,
          );
        } on ProcessException {
          // Fall back to direct child kill below.
        }
      }
    }
    process.kill(ProcessSignal.sigkill);
  }

  static Future<void> _restoreOwnerPermissions(String dir) async {
    if (Platform.isWindows) return;
    final chmod = File('/usr/bin/chmod').existsSync()
        ? '/usr/bin/chmod'
        : File('/bin/chmod').existsSync()
        ? '/bin/chmod'
        : null;
    if (chmod == null) return;
    try {
      if (!await Directory(dir).exists()) return;
      await Process.run(
        chmod,
        ['-R', 'u+rwx', '--', dir],
        environment: const {'LC_ALL': 'C'},
        includeParentEnvironment: false,
      );
    } on ProcessException {
      // Best-effort cleanup.
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }

  static bool _isTransientFsError(FileSystemException error) {
    if (error is PathNotFoundException) return true;
    final code = error.osError?.errorCode;
    return code == 2 || (Platform.isWindows && code == 32);
  }

  static Future<({int bytes, int count, bool unreadable})> _measureDir(
    Directory root,
  ) async {
    var bytes = 0;
    var count = 0;
    final pending = <Directory>[root];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      try {
        await for (final entity in current.list(followLinks: false)) {
          count++;
          try {
            final type = await FileSystemEntity.type(
              entity.path,
              followLinks: false,
            );
            if (type == FileSystemEntityType.directory) {
              pending.add(Directory(entity.path));
            } else if (type == FileSystemEntityType.file) {
              final stat = await FileStat.stat(entity.path);
              if (stat.size > 0) bytes += stat.size;
            }
          } on FileSystemException catch (error) {
            if (!_isTransientFsError(error)) {
              return (bytes: bytes, count: count, unreadable: true);
            }
          }
        }
      } on FileSystemException catch (error) {
        if (!_isTransientFsError(error)) {
          return (bytes: bytes, count: count, unreadable: true);
        }
      }
    }
    return (bytes: bytes, count: count, unreadable: false);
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

  static void validateExecutable(String executable) {
    if (executable.isEmpty || !p.isAbsolute(executable)) {
      throw StateError('DEPOT_DOWNLOADER_BIN must be an absolute path');
    }
    if (FileSystemEntity.typeSync(executable, followLinks: false) !=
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
    validateExecutable(executable);

    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    checkCancelled();
    final folder = await stage.createTemp('steam-');
    final outDir = await Directory(p.join(folder.path, 'depot')).create();
    final pending = File(p.join(folder.path, 'pending.part'));
    final credBytes = Uint8List.fromList(utf8.encode('$username\n$token\n'));
    File? finalFile;
    Process? process;
    Future<void>? pendingKill;
    Timer? watcher;
    var wasCancelled = false;
    var wasTimedOut = false;
    var wasOverLimit = false;
    var processExited = false;
    var polling = false;
    final useProcessGroup =
        _startProcess == _defaultStartProcess &&
        _setsidPath() != null &&
        _killPath() != null;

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

      Future<void> triggerKill(Process target) {
        if (processExited) return Future<void>.value();
        return pendingKill ??= _killProcessTree(
          target,
          processGroup: useProcessGroup,
        );
      }

      final elapsed = Stopwatch()..start();
      watcher = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (processExited || wasCancelled || wasTimedOut || wasOverLimit) {
          return;
        }
        if (cancelled?.call() == true) {
          wasCancelled = true;
          unawaited(triggerKill(child));
          return;
        }
        if (elapsed.elapsed >= timeout) {
          wasTimedOut = true;
          unawaited(triggerKill(child));
          return;
        }
        if (polling) return;
        polling = true;
        unawaited(
          _measureDir(outDir)
              .then((usage) {
                if (processExited ||
                    wasCancelled ||
                    wasTimedOut ||
                    wasOverLimit) {
                  return null;
                }
                if (usage.unreadable ||
                    usage.bytes > maxBytes ||
                    usage.count > maxFiles) {
                  wasOverLimit = true;
                  return triggerKill(child);
                }
                return null;
              })
              .catchError((Object _) {})
              .whenComplete(() => polling = false),
        );
      });

      final exitCode = await child.exitCode;
      processExited = true;
      process = null;
      watcher.cancel();
      watcher = null;
      if (pendingKill != null) {
        await pendingKill;
        pendingKill = null;
      }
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

      await _restoreOwnerPermissions(outDir.path);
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
      final target = File(p.join(folder.path, computed));
      finalFile = await pending.rename(target.path);
      return finalFile;
    } catch (_) {
      watcher?.cancel();
      if (process != null && !processExited) {
        pendingKill ??= _killProcessTree(
          process,
          processGroup: useProcessGroup,
        );
        await pendingKill;
        pendingKill = null;
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -9,
        );
        processExited = true;
        process = null;
      } else if (pendingKill != null) {
        await pendingKill;
        pendingKill = null;
      }
      if (finalFile != null && await finalFile.exists()) {
        await finalFile.delete();
      }
      if (await pending.exists()) await pending.delete();
      await _restoreOwnerPermissions(outDir.path);
      if (await outDir.exists()) await outDir.delete(recursive: true);
      if (await folder.exists()) await folder.delete();
      rethrow;
    } finally {
      watcher?.cancel();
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
    final done = Completer<void>();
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
      worker = await Isolate.spawn(_zipIsolateEntry, (
        port.sendPort,
        entries,
        destinationPath,
      ), onError: errors.sendPort);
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
      port.close();
      errors.close();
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
      final relative = p
          .relative(entity.path, from: root.path)
          .split(p.separator)
          .join('/');
      files.add((path: entity.path, relative: relative));
    }
    files.sort((a, b) => a.relative.compareTo(b.relative));
    return files;
  }
}
