import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import '../domain/types.dart';
import '../runtime/process_group.dart';

/// Optional DLsite worker backed by Python `dlsite-async` + `curl-cffi`
/// (`DLSITE_WORKER_BIN` + `DLSITE_WORKER_SCRIPT`). Runs one-shot isolated
/// subprocesses with credentials delivered exclusively over stdin JSON and
/// never via CLI arguments or environment variables.
final class DlsiteWorker {
  DlsiteWorker({
    required this.executable,
    required this.scriptPath,
    this.environment,
    this.maxBytes = maxDownloadBytes,
    IsolatedProcessStarter? startProcess,
  }) : _startProcess = startProcess ?? IsolatedProcess.start;

  static const defaultMaxBytes = maxDownloadBytes;
  static const _maxStdoutBytes = 4 << 20;
  static const _maxStderrLineBytes = 4096;
  static const _progressPrefix = 'VNV_PROGRESS ';
  static const _allowedEnvironmentKeys = ['PATH', 'LANG', 'HOME', 'TMPDIR'];
  static final _productIdPattern = RegExp(r'^[RBV]J\d{6,8}$');

  static DownloadProgress? parseProgressLine(
    String line, {
    required int maxBytes,
  }) {
    if (!line.startsWith(_progressPrefix) || line.length > _maxStderrLineBytes) {
      return null;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(line.substring(_progressPrefix.length));
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final phase = switch (decoded['phase']) {
      'downloading' => DownloadPhase.downloading,
      'packing' => DownloadPhase.packing,
      'verifying' => DownloadPhase.verifying,
      _ => null,
    };
    final downloadedBytes = decoded['downloadedBytes'];
    if (phase == null ||
        downloadedBytes is! int ||
        downloadedBytes < 0 ||
        downloadedBytes > maxBytes) {
      return null;
    }
    final rawTotal = decoded['totalBytes'];
    final int? totalBytes =
        rawTotal is int && rawTotal > 0 && rawTotal <= maxBytes
        ? rawTotal
        : null;
    final rawFraction = decoded['progress'];
    final double? fraction =
        rawFraction is num && rawFraction.toDouble().isFinite
        ? rawFraction.toDouble().clamp(0.0, 1.0)
        : null;
    final rawPart = decoded['part'];
    final rawParts = decoded['parts'];
    final bool validParts =
        rawPart is int &&
        rawParts is int &&
        rawParts >= 1 &&
        rawParts <= 100 &&
        rawPart >= 1 &&
        rawPart <= rawParts;
    return DownloadProgress(
      phase: phase,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      fraction: fraction,
      part: validParts && rawParts > 1 ? rawPart : null,
      parts: validParts && rawParts > 1 ? rawParts : null,
    );
  }

  static Future<void> _consumeStderr(
    Stream<List<int>> stream, {
    required int maxBytes,
    DownloadProgressCallback? onProgress,
  }) async {
    final lineBuffer = <int>[];
    var dropLine = false;
    void flushLine() {
      if (dropLine || lineBuffer.isEmpty) {
        lineBuffer.clear();
        dropLine = false;
        return;
      }
      if (onProgress != null) {
        try {
          final raw = utf8.decode(lineBuffer, allowMalformed: true);
          final trimmed = raw.endsWith('\r')
              ? raw.substring(0, raw.length - 1)
              : raw;
          final parsed = parseProgressLine(trimmed, maxBytes: maxBytes);
          if (parsed != null) onProgress(parsed);
        } on Object {
          // Never allow progress parsing or listeners to break or leak stderr.
        }
      }
      lineBuffer.clear();
    }

    await for (final chunk in stream) {
      for (final byte in chunk) {
        if (byte == 0x0A) {
          flushLine();
        } else if (!dropLine) {
          if (lineBuffer.length >= _maxStderrLineBytes) {
            lineBuffer.clear();
            dropLine = true;
          } else {
            lineBuffer.add(byte);
          }
        }
      }
    }
    flushLine();
  }

  final String executable;
  final String scriptPath;
  final Map<String, String>? environment;
  final int maxBytes;
  final IsolatedProcessStarter _startProcess;

  static DlsiteWorker? fromEnvironment([Map<String, String>? env]) {
    final source = env ?? Platform.environment;
    final bin = source['DLSITE_WORKER_BIN']?.trim() ?? '';
    final script = source['DLSITE_WORKER_SCRIPT']?.trim() ?? '';
    if (bin.isEmpty || script.isEmpty) return null;
    return DlsiteWorker(
      executable: bin,
      scriptPath: script,
      environment: source,
    );
  }

  static Map<String, String> scrubbedEnvironment([
    Map<String, String>? source,
  ]) {
    final env = source ?? Platform.environment;
    final result = <String, String>{
      for (final key in _allowedEnvironmentKeys)
        if (env[key] case final String value when value.isNotEmpty) key: value,
      'PYTHONDONTWRITEBYTECODE': '1',
    };
    if (result['TMPDIR'] case final String tmpDir when tmpDir.isNotEmpty) {
      result['HOME'] = tmpDir;
    }
    return result;
  }

  static DownloadFailureReason mapError(String? code) => switch (code) {
    'challenge' => DownloadFailureReason.dlsiteChallengeRequired,
    'credentials' || 'session' => DownloadFailureReason.storeSessionExpired,
    'content_denied' => DownloadFailureReason.contentDenied,
    'limit' => DownloadFailureReason.quotaExceeded,
    _ => DownloadFailureReason.failed,
  };

  Future<void> _validatePaths() async {
    if (!path.isAbsolute(executable) || !path.isAbsolute(scriptPath)) {
      throw StateError('DLsite worker paths must be absolute');
    }
    // Debian installs /usr/bin/python3 as a symlink to python3.X.
    if (await FileSystemEntity.type(executable, followLinks: true) !=
            FileSystemEntityType.file ||
        await FileSystemEntity.type(scriptPath, followLinks: false) !=
            FileSystemEntityType.file) {
      throw StateError('DLsite worker is unavailable');
    }
  }

  Future<Json> _invoke(
    Json payload, {
    required Duration timeout,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
  }) async {
    await _validatePaths();
    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    checkCancelled();
    final useProcessGroup =
        Platform.isLinux && _startProcess == IsolatedProcess.start;
    if (useProcessGroup) {
      await IsolatedProcess.ensureAvailableOnLinux();
    }
    final process = await _startProcess(
      executable,
      ['-I', '-B', scriptPath],
      environment: scrubbedEnvironment(environment),
      includeParentEnvironment: false,
    );
    var processExited = false;
    var killSent = false;
    var wasCancelled = false;
    var wasTimedOut = false;

    void triggerKill() {
      if (processExited || killSent) return;
      killSent = true;
      IsolatedProcess.killTree(process, processGroup: useProcessGroup);
    }

    final elapsed = Stopwatch()..start();
    final watcher = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (processExited || wasCancelled || wasTimedOut) return;
      if (cancelled?.call() == true) {
        wasCancelled = true;
        triggerKill();
      } else if (elapsed.elapsed >= timeout) {
        wasTimedOut = true;
        triggerKill();
      }
    });

    final stdoutBuffer = <int>[];
    var stdoutOverflow = false;
    final stdoutDone = process.stdout
        .listen((chunk) {
          if (stdoutOverflow) return;
          if (stdoutBuffer.length + chunk.length > _maxStdoutBytes) {
            stdoutOverflow = true;
            triggerKill();
            return;
          }
          stdoutBuffer.addAll(chunk);
        })
        .asFuture<void>();
    final stderrDone = _consumeStderr(
      process.stderr,
      maxBytes: maxBytes,
      onProgress: onProgress,
    );

    try {
      process.stdin.add(utf8.encode(jsonEncode(payload)));
      await process.stdin.close();
    } on IOException {
      // Child may exit before consuming stdin.
    }

    try {
      await process.exitCode;
      processExited = true;
      watcher.cancel();
      await Future.wait([stdoutDone, stderrDone]).timeout(
        const Duration(seconds: 5),
        onTimeout: () => const [null, null],
      );
      if (wasCancelled) throw StateError('Download cancelled');
      if (wasTimedOut) {
        throw const DownloadFailureException(DownloadFailureReason.timeout);
      }
      if (stdoutOverflow) {
        throw const DownloadFailureException(
          DownloadFailureReason.quotaExceeded,
        );
      }
      final Json decoded;
      try {
        final raw = jsonDecode(utf8.decode(stdoutBuffer));
        if (raw is! Json) {
          throw const FormatException();
        }
        decoded = raw;
      } on Object {
        throw const DownloadFailureException(DownloadFailureReason.failed);
      }
      if (decoded['ok'] != true) {
        throw DownloadFailureException(mapError(decoded['error'] as String?));
      }
      return decoded;
    } finally {
      watcher.cancel();
      if (!processExited) {
        triggerKill();
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -9,
        );
      }
    }
  }

  Future<List<Json>> login({
    required String loginId,
    required String password,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final result = await _invoke(
      {'op': 'login', 'loginId': loginId, 'password': password},
      timeout: timeout,
    );
    final rawCookies = result['cookies'];
    if (rawCookies is! List ||
        rawCookies.isEmpty ||
        !rawCookies.every((entry) => entry is Json)) {
      throw const DownloadFailureException(
        DownloadFailureReason.storeSessionExpired,
      );
    }
    return rawCookies.cast<Json>();
  }

  Future<({List<Json> items, List<Json>? cookies})> purchases({
    required List<Json> cookies,
    required bool standardOnly,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final result = await _invoke(
      {
        'op': 'purchases',
        'cookies': cookies,
        'standardOnly': standardOnly,
      },
      timeout: timeout,
    );
    final rawItems = result['items'];
    if (rawItems is! List || !rawItems.every((entry) => entry is Json)) {
      throw const DownloadFailureException(DownloadFailureReason.failed);
    }
    final refreshedCookies = result['cookies'];
    if (refreshedCookies != null &&
        (refreshedCookies is! List ||
            !refreshedCookies.every((entry) => entry is Json))) {
      throw const DownloadFailureException(DownloadFailureReason.failed);
    }
    return (
      items: rawItems.cast<Json>(),
      cookies: refreshedCookies is List ? refreshedCookies.cast<Json>() : null,
    );
  }

  Future<File> download({
    required List<Json> cookies,
    required String productId,
    required bool standardOnly,
    required Directory stage,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
    Duration timeout = const Duration(hours: 4),
  }) async {
    final normalizedId = productId.trim().toUpperCase();
    if (!_productIdPattern.hasMatch(normalizedId)) {
      throw const FormatException('Invalid DLsite product ID');
    }
    final folder = await stage.createTemp('dlsite-');
    File? output;
    try {
      final result = await _invoke(
        {
          'op': 'download',
          'cookies': cookies,
          'productId': normalizedId,
          'standardOnly': standardOnly,
          'outputDir': folder.path,
          'maxBytes': maxBytes,
        },
        timeout: timeout,
        cancelled: cancelled,
        onProgress: onProgress,
      );
      final digest = result['sha256'];
      if (digest is! String || !isSha256Hex(digest)) {
        throw const DownloadFailureException(DownloadFailureReason.failed);
      }
      final candidate = File(path.join(folder.path, digest));
      if (await FileSystemEntity.type(candidate.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const DownloadFailureException(DownloadFailureReason.failed);
      }
      output = candidate;
      return candidate;
    } catch (_) {
      if (output != null && await output.exists()) {
        await output.delete();
      }
      if (await folder.exists()) {
        await folder.delete(recursive: true);
      }
      rethrow;
    }
  }
}
