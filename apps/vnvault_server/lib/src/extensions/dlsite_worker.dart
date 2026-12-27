import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'download_failure.dart';
import 'runner.dart';

typedef DlsiteProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required bool includeParentEnvironment,
});

typedef _PosixKillNative = Int32 Function(Int32 pid, Int32 sig);
typedef _PosixKillDart = int Function(int pid, int sig);

/// Optional DLsite worker backed by Python `dlsite-async` + `curl-cffi`
/// (`DLSITE_WORKER_BIN` + `DLSITE_WORKER_SCRIPT`). Runs one-shot isolated
/// subprocesses with credentials delivered exclusively over stdin JSON and
/// never via CLI arguments or environment variables.
final class DlsiteWorker {
  DlsiteWorker({
    required this.executable,
    required this.scriptPath,
    this.environment,
    this.maxBytes = defaultMaxBytes,
    DlsiteProcessStarter? startProcess,
  }) : _startProcess = startProcess ?? _defaultStartProcess;

  static const defaultMaxBytes = 32 << 30;
  static const _maxStdoutBytes = 4 << 20;
  static const _sigKill = 9;
  static const _allowedEnv = ['PATH', 'LANG', 'HOME', 'TMPDIR'];
  static final _productIdPattern = RegExp(r'^[RBV]J\d{6,8}$');
  static final _PosixKillDart? _posixKill = _loadPosixKill();

  final String executable;
  final String scriptPath;
  final Map<String, String>? environment;
  final int maxBytes;
  final DlsiteProcessStarter _startProcess;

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
      for (final key in _allowedEnv)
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
    if (await FileSystemEntity.type(executable, followLinks: false) !=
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
  }) async {
    await _validatePaths();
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
      _killProcessTree(process, processGroup: useProcessGroup);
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
    final stderrDone = process.stderr.drain<void>();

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
    if (rawCookies is! List || rawCookies.isEmpty) {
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
    if (rawItems is! List) {
      throw const DownloadFailureException(DownloadFailureReason.failed);
    }
    final refreshedCookies = result['cookies'];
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
