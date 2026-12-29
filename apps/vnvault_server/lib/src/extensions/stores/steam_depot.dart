import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import '../../filesystem/safe_filesystem.dart';
import '../domain/steam_credential.dart';
import '../domain/types.dart';
import '../runtime/process_group.dart';

/// Optional Steam depot downloader backed by `SteamRE/DepotDownloader` (or a
/// compatible foreground CLI via `DEPOT_DOWNLOADER_BIN`). Relies on a
/// pre-seeded `-remember-password` session stored in `DEPOT_DOWNLOADER_DATA_DIR`
/// (never accepts or stores Steam passwords). Always packages output as a
/// stored ZIP archive ready for `promoteStagedArchive`.
final class SteamDepotDownloader {
  SteamDepotDownloader({
    required this.executable,
    this.dataDirectory,
    this.environment,
    this.maxFiles = defaultMaxFiles,
    this.maxBytes = maxDownloadBytes,
    IsolatedProcessStarter? startProcess,
  }) : _startProcess = startProcess ?? IsolatedProcess.start;

  static const defaultMaxFiles = 20000;
  static const defaultMaxBytes = maxDownloadBytes;
  static const _maxOutputTailBytes = 8192;
  static const _maxLineBytes = 1024;
  static final _progressPercentPattern = RegExp(r'^\s*(\d+(?:\.\d+)?)%\s+');

  static double? parseProgressPercent(String line) {
    final match = _progressPercentPattern.firstMatch(line);
    if (match == null) return null;
    final parsed = double.tryParse(match[1]!);
    if (parsed == null || !parsed.isFinite) return null;
    return (parsed / 100).clamp(0.0, 1.0);
  }

  final String executable;
  final String? dataDirectory;
  final Map<String, String>? environment;
  final int maxFiles;
  final int maxBytes;
  final IsolatedProcessStarter _startProcess;

  static final appIdPattern = steamAppIdPattern;
  static const _allowedEnvironmentKeys = [
    'PATH',
    'LANG',
    'HOME',
    'TMPDIR',
    'XDG_DATA_HOME',
    'XDG_CONFIG_HOME',
    'DOTNET_BUNDLE_EXTRACT_BASE_DIR',
  ];

  static const _sessionFailureTokens = [
    'enter account password',
    'steam guard',
    'two-factor',
    'twofactor',
    'accessdenied',
    'invalidpassword',
    'login failure',
    'unable to login',
    'no cached credentials',
    'authenticator',
    'confirmation on your mobile',
    'account logon denied',
    'logon requires a username and password or access token',
    'expired session',
    'token expired',
    'login expired',
    'access token',
  ];

  static const _unavailableFailureTokens = [
    'is not available from this account',
    'does not own',
    'no license',
    'no depot',
    'app not found',
    'not found in account',
    'cannot download',
  ];

  static SteamDepotDownloader? fromEnvironment([Map<String, String>? env]) {
    final source = env ?? Platform.environment;
    final bin = source['DEPOT_DOWNLOADER_BIN']?.trim() ?? '';
    if (bin.isEmpty) return null;
    final rawDataDirectory = source['DEPOT_DOWNLOADER_DATA_DIR']?.trim() ?? '';
    return SteamDepotDownloader(
      executable: bin,
      dataDirectory: rawDataDirectory.isEmpty ? null : rawDataDirectory,
      environment: source,
    );
  }

  static Map<String, String> scrubbedEnvironment([
    Map<String, String>? source,
    String? dataDirectory,
  ]) {
    final env = source ?? Platform.environment;
    final result = <String, String>{
      for (final key in _allowedEnvironmentKeys)
        if (env[key] case final String value when value.isNotEmpty) key: value,
    };
    if (result['TMPDIR'] case final String tmpDir
        when !result.containsKey('DOTNET_BUNDLE_EXTRACT_BASE_DIR')) {
      result['DOTNET_BUNDLE_EXTRACT_BASE_DIR'] = tmpDir;
    }
    if (dataDirectory != null && dataDirectory.isNotEmpty) {
      result['HOME'] = dataDirectory;
      result['XDG_DATA_HOME'] = dataDirectory;
      result['XDG_CONFIG_HOME'] = dataDirectory;
    }
    return result;
  }

  static Future<void> prepareDataDirectory(String dataDirectory) async {
    if (!path.isAbsolute(dataDirectory)) {
      throw StateError('DEPOT_DOWNLOADER_DATA_DIR must be an absolute path');
    }
    final type = await FileSystemEntity.type(dataDirectory, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await Directory(dataDirectory).create(recursive: true);
    } else if (type != FileSystemEntityType.directory) {
      throw StateError('DEPOT_DOWNLOADER_DATA_DIR must be a directory');
    }
  }

  String? resolveDataDirectory({String accountId = defaultStoreAccountId}) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    final base = dataDirectory;
    if (base == null) return null;
    if (accountId == defaultStoreAccountId) return base;
    if (!path.isAbsolute(base)) {
      throw StateError('DEPOT_DOWNLOADER_DATA_DIR must be an absolute path');
    }
    final normalizedBase = path.normalize(base);
    final resolved = path.normalize(
      path.join(normalizedBase, 'accounts', accountId),
    );
    if (!path.isWithin(normalizedBase, resolved)) {
      throw StateError('Invalid Steam account directory');
    }
    return resolved;
  }

  Future<String?> _resolveSecondaryAccountsRoot() async {
    final base = dataDirectory;
    if (base == null) return null;
    if (!path.isAbsolute(base)) {
      throw StateError('DEPOT_DOWNLOADER_DATA_DIR must be an absolute path');
    }
    final baseType = await FileSystemEntity.type(base, followLinks: false);
    if (baseType == FileSystemEntityType.notFound) return null;
    if (baseType != FileSystemEntityType.directory) {
      throw StateError('DEPOT_DOWNLOADER_DATA_DIR must be a directory');
    }
    final root = await Directory(base).resolveSymbolicLinks();
    final accountsPath = path.join(root, 'accounts');
    final accountsType = await FileSystemEntity.type(
      accountsPath,
      followLinks: false,
    );
    if (accountsType == FileSystemEntityType.notFound) return null;
    if (accountsType != FileSystemEntityType.directory) {
      throw StateError('Invalid Steam accounts directory');
    }
    final accountsRoot = await Directory(accountsPath).resolveSymbolicLinks();
    if (!path.equals(accountsRoot, accountsPath) ||
        !path.isWithin(root, accountsRoot)) {
      throw StateError('Invalid Steam accounts directory');
    }
    return accountsRoot;
  }

  Future<void> _deleteSecondaryDirectory(
    String accountsRoot,
    String accountId,
  ) async {
    final targetPath = path.join(accountsRoot, accountId);
    final targetType = await FileSystemEntity.type(
      targetPath,
      followLinks: false,
    );
    if (targetType == FileSystemEntityType.notFound) return;
    if (targetType != FileSystemEntityType.directory) {
      throw StateError('Invalid Steam account directory');
    }
    final targetRoot = await Directory(targetPath).resolveSymbolicLinks();
    if (!path.equals(targetRoot, targetPath) ||
        !path.isWithin(accountsRoot, targetRoot)) {
      throw StateError('Invalid Steam account directory');
    }
    await restoreOwnerPermissions(targetRoot);
    await Directory(targetRoot).delete(recursive: true);
  }

  Future<void> clearAccountSession(String accountId) async {
    if (accountId == defaultStoreAccountId ||
        !isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    final accountsRoot = await _resolveSecondaryAccountsRoot();
    if (accountsRoot == null) return;
    await _deleteSecondaryDirectory(accountsRoot, accountId);
  }

  Future<void> clearAllSecondarySessions() async {
    final accountsRoot = await _resolveSecondaryAccountsRoot();
    if (accountsRoot == null) return;
    await for (final entry in Directory(
      accountsRoot,
    ).list(followLinks: false)) {
      final name = path.basename(entry.path);
      if (name == defaultStoreAccountId || !isValidStoreAccountId(name)) {
        continue;
      }
      final type = await FileSystemEntity.type(entry.path, followLinks: false);
      if (type != FileSystemEntityType.directory) continue;
      await _deleteSecondaryDirectory(accountsRoot, name);
    }
  }

  static List<String> buildArguments({
    required String appId,
    required String outputDirectory,
    required String username,
    String operatingSystem = 'windows',
  }) {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    if (!SteamCredential.usernamePattern.hasMatch(username)) {
      throw const FormatException('Invalid Steam username');
    }
    if (!SteamCredential.allowedOperatingSystems.contains(operatingSystem)) {
      throw const FormatException('Invalid Steam operating system');
    }
    return [
      '-app',
      appId,
      '-dir',
      outputDirectory,
      '-os',
      operatingSystem,
      '-username',
      username,
      '-remember-password',
    ];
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

  static DownloadFailureReason classifyFailure(String output) {
    final normalized = output.toLowerCase();
    for (final token in _sessionFailureTokens) {
      if (normalized.contains(token)) {
        return DownloadFailureReason.steamSessionRequired;
      }
    }
    for (final token in _unavailableFailureTokens) {
      if (normalized.contains(token)) {
        return DownloadFailureReason.steamAppUnavailable;
      }
    }
    return DownloadFailureReason.failed;
  }

  static Future<String> _drainBoundedTail(
    Stream<List<int>> stream, {
    void Function(String line)? onLine,
  }) async {
    final buffer = <int>[];
    final lineBuffer = <int>[];
    var dropLine = false;
    void flushLine() {
      if (dropLine || lineBuffer.isEmpty) {
        lineBuffer.clear();
        dropLine = false;
        return;
      }
      if (onLine != null) {
        try {
          onLine(utf8.decode(lineBuffer, allowMalformed: true));
        } on Object {
          // Ignore progress listener errors during stdout drain.
        }
      }
      lineBuffer.clear();
    }

    await for (final chunk in stream) {
      if (chunk.length >= _maxOutputTailBytes) {
        buffer
          ..clear()
          ..addAll(chunk.sublist(chunk.length - _maxOutputTailBytes));
      } else {
        final overflow = buffer.length + chunk.length - _maxOutputTailBytes;
        if (overflow > 0) {
          buffer.removeRange(0, overflow);
        }
        buffer.addAll(chunk);
      }
      if (onLine != null) {
        for (final byte in chunk) {
          if (byte == 0x0A || byte == 0x0D) {
            flushLine();
          } else if (!dropLine) {
            if (lineBuffer.length >= _maxLineBytes) {
              lineBuffer.clear();
              dropLine = true;
            } else {
              lineBuffer.add(byte);
            }
          }
        }
      }
    }
    if (onLine != null) flushLine();
    return utf8.decode(buffer, allowMalformed: true);
  }

  Future<File> download({
    required String appId,
    required String username,
    String operatingSystem = 'windows',
    String accountId = defaultStoreAccountId,
    required Directory stage,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
    Duration timeout = const Duration(hours: 4),
  }) async {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    if (!SteamCredential.usernamePattern.hasMatch(username)) {
      throw const FormatException('Invalid Steam username');
    }
    if (!SteamCredential.allowedOperatingSystems.contains(operatingSystem)) {
      throw const FormatException('Invalid Steam operating system');
    }
    final accountDataDir = resolveDataDirectory(accountId: accountId);
    await validateExecutable(executable);
    if (accountDataDir != null) {
      await prepareDataDirectory(accountDataDir);
    }

    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    checkCancelled();
    final useProcessGroup =
        Platform.isLinux && _startProcess == IsolatedProcess.start;
    if (useProcessGroup) {
      await IsolatedProcess.ensureAvailableOnLinux();
    }
    final folder = await stage.createTemp('steam-');
    final outDir = await Directory(path.join(folder.path, 'depot')).create();
    final pending = File(path.join(folder.path, 'pending.part'));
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
      final args = buildArguments(
        appId: appId,
        outputDirectory: outDir.path,
        username: username,
        operatingSystem: operatingSystem,
      );
      final env = scrubbedEnvironment(environment, accountDataDir);
      process = await _startProcess(
        executable,
        args,
        environment: env,
        includeParentEnvironment: false,
      );

      void report(DownloadProgress progress) {
        try {
          onProgress?.call(progress);
        } on Object {
          // Progress listeners must never break a transfer.
        }
      }

      final throttle = Stopwatch()..start();
      var lastMeasuredBytes = 0;
      var emittedDownload = false;
      double? latestPercent;
      void emitDownloading({bool force = false}) {
        if (!force && emittedDownload && throttle.elapsedMilliseconds < 200) {
          return;
        }
        emittedDownload = true;
        throttle.reset();
        report(
          DownloadProgress(
            phase: DownloadPhase.downloading,
            downloadedBytes: lastMeasuredBytes,
            fraction: latestPercent,
          ),
        );
      }

      final child = process;
      final outTail = _drainBoundedTail(
        child.stdout,
        onLine: (line) {
          final pct = parseProgressPercent(line);
          if (pct != null) {
            latestPercent = pct;
            emitDownloading();
          }
        },
      );
      final errTail = _drainBoundedTail(child.stderr);
      unawaited(child.stdin.done.then<void>((_) {}, onError: (Object _) {}));
      try {
        await child.stdin.close();
      } on IOException {
        // The process may exit before stdin closes.
      }

      void triggerKill(Process target) {
        if (processExited || killSent) return;
        killSent = true;
        IsolatedProcess.killTree(target, processGroup: useProcessGroup);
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
              return;
            }
            lastMeasuredBytes = usage.bytes;
            emitDownloading();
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
      final tails = await Future.wait([outTail, errTail])
          .timeout(const Duration(seconds: 5), onTimeout: () => const ['', '']);
      if (wasCancelled) throw StateError('Download cancelled');
      if (wasTimedOut) {
        throw const DownloadFailureException(DownloadFailureReason.timeout);
      }
      if (wasOverLimit) {
        throw const DownloadFailureException(
          DownloadFailureReason.quotaExceeded,
        );
      }
      checkCancelled();
      if (exitCode != 0) {
        throw DownloadFailureException(
          classifyFailure('${tails[0]}\n${tails[1]}'),
        );
      }

      final collected = await _collectFiles(
        outDir,
        maxFiles: maxFiles,
        maxBytes: maxBytes,
        checkCancelled: checkCancelled,
      );
      if (collected.files.isEmpty) {
        throw const DownloadFailureException(DownloadFailureReason.failed);
      }
      lastMeasuredBytes = collected.totalBytes;
      emitDownloading(force: true);
      await _zipFilesCancellable(
        collected.files,
        pending.path,
        totalBytes: collected.totalBytes,
        cancelled: cancelled,
        onProgress: report,
        remaining: timeout - elapsed.elapsed,
      );
      checkCancelled();

      await restoreOwnerPermissions(outDir.path);
      if (await outDir.exists()) {
        await outDir.delete(recursive: true);
      }

      checkCancelled();
      final pendingBytes = await pending.length();
      var hashed = 0;
      throttle.reset();
      void emitVerify({bool force = false}) {
        if (!force && throttle.elapsedMilliseconds < 200) return;
        throttle.reset();
        report(
          DownloadProgress(
            phase: DownloadPhase.verifying,
            downloadedBytes: hashed,
            totalBytes: pendingBytes > 0 ? pendingBytes : null,
            fraction: pendingBytes > 0
                ? (hashed / pendingBytes).clamp(0.0, 1.0)
                : null,
          ),
        );
      }

      emitVerify(force: true);
      final digest = await sha256
          .bind(
            pending.openRead().map((chunk) {
              checkCancelled();
              hashed += chunk.length;
              emitVerify();
              return chunk;
            }),
          )
          .single;
      emitVerify(force: true);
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
          IsolatedProcess.killTree(process, processGroup: useProcessGroup);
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
    }
  }

  static Future<void> _zipFilesCancellable(
    List<({String path, String relative, int size})> entries,
    String destinationPath, {
    required int totalBytes,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
    required Duration remaining,
  }) async {
    if (remaining <= Duration.zero) {
      throw const DownloadFailureException(DownloadFailureReason.timeout);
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
        if (message case ('progress', final int packed, final int total)) {
          onProgress?.call(
            DownloadProgress(
              phase: DownloadPhase.packing,
              downloadedBytes: packed,
              totalBytes: total > 0 ? total : null,
              fraction: total > 0 ? (packed / total).clamp(0.0, 1.0) : null,
            ),
          );
          return;
        }
        if (message == 'ok') {
          done.complete();
        } else if (message == 'cancelled') {
          done.completeError(StateError('Download cancelled'));
        } else {
          done.completeError(
            const DownloadFailureException(DownloadFailureReason.failed),
          );
        }
      });
      errors.listen((_) {
        if (!done.isCompleted) {
          done.completeError(
            const DownloadFailureException(DownloadFailureReason.failed),
          );
        }
      });
      worker = await Isolate.spawn(
        _zipIsolateEntry,
        (port.sendPort, entries, destinationPath, totalBytes),
        onError: errors.sendPort,
        onExit: exited.sendPort,
      );
      final elapsed = Stopwatch()..start();
      guard = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (stopping || done.isCompleted) return;
        if (cancelled?.call() == true) {
          requestStop(StateError('Download cancelled'));
        } else if (elapsed.elapsed >= remaining) {
          requestStop(
            const DownloadFailureException(DownloadFailureReason.timeout),
          );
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
    (SendPort, List<({String path, String relative, int size})>, String, int)
    args,
  ) async {
    final (port, entries, destinationPath, totalBytes) = args;
    final control = ReceivePort();
    var stop = false;
    final sub = control.listen((_) => stop = true);
    port.send(control.sendPort);
    final encoder = ZipFileEncoder();
    var created = false;
    var status = 'err';
    final throttle = Stopwatch()..start();
    var packedBytes = 0;
    try {
      encoder.create(destinationPath, level: ZipFileEncoder.store);
      created = true;
      port.send(('progress', 0, totalBytes));
      var cancelled = false;
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        await Future<void>.delayed(Duration.zero);
        if (stop) {
          cancelled = true;
          break;
        }
        final file = File(entry.path);
        final stat = file.statSync();
        final stream = InputFileStream(entry.path);
        try {
          // Construct ArchiveFile directly so POSIX relative names bypass
          // host-platform path.toUri rewriting inside ZipFileEncoder.addFileSync.
          final archiveFile = ArchiveFile.stream(entry.relative, stream)
            ..compression = CompressionType.none
            ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000
            ..mode = Platform.isWindows ? stat.mode & ~0x12 : stat.mode;
          encoder.addArchiveFile(archiveFile);
        } finally {
          stream.closeSync();
        }
        packedBytes += entry.size;
        if (throttle.elapsedMilliseconds >= 200 || i == entries.length - 1) {
          throttle.reset();
          port.send(('progress', packedBytes, totalBytes));
        }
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

  static Future<
    ({List<({String path, String relative, int size})> files, int totalBytes})
  >
  _collectFiles(
    Directory root, {
    required int maxFiles,
    required int maxBytes,
    required void Function() checkCancelled,
  }) async {
    final files = <({String path, String relative, int size})>[];
    final seenLower = <String>{};
    var totalBytes = 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      checkCancelled();
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw StateError('Unexpected symlink in Steam depot output');
      }
      final relative = path
          .relative(entity.path, from: root.path)
          .split(path.separator)
          .join('/');
      if (relative.split('/').any(excludedFromBuild)) {
        continue;
      }
      if (type == FileSystemEntityType.directory) continue;
      if (type != FileSystemEntityType.file || entity is! File) {
        throw StateError('Unexpected entry in Steam depot output');
      }
      if (!isPortablePath(relative) || !seenLower.add(relative.toLowerCase())) {
        throw const FormatException('Unsafe entry in Steam depot output');
      }
      if (files.length >= maxFiles) {
        throw const DownloadFailureException(
          DownloadFailureReason.quotaExceeded,
        );
      }
      final stat = await FileStat.stat(entity.path);
      if (stat.type != FileSystemEntityType.file || stat.size < 0) {
        throw StateError('Unexpected entry in Steam depot output');
      }
      if (stat.size > maxBytes - totalBytes) {
        throw const DownloadFailureException(
          DownloadFailureReason.quotaExceeded,
        );
      }
      totalBytes += stat.size;
      files.add((path: entity.path, relative: relative, size: stat.size));
    }
    files.sort((a, b) => a.relative.compareTo(b.relative));
    return (files: files, totalBytes: totalBytes);
  }
}
