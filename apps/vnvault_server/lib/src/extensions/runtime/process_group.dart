import 'dart:ffi';
import 'dart:io';

typedef IsolatedProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required bool includeParentEnvironment,
});

typedef _PosixKillNative = Int32 Function(Int32 pid, Int32 sig);
typedef _PosixKillDart = int Function(int pid, int sig);

/// Launches subprocesses in a dedicated POSIX session (`setsid`) on Linux and
/// terminates the entire process group with `SIGKILL` even if the leader has
/// already exited.
final class IsolatedProcess {
  IsolatedProcess._();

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

  static Future<void> ensureAvailableOnLinux() async {
    if (!Platform.isLinux) return;
    if (await _setsidPath() == null || _posixKill == null) {
      throw StateError('Process-group isolation unavailable on Linux');
    }
  }

  static Future<Process> start(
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

  static void killTree(Process process, {required bool processGroup}) {
    final pid = process.pid;
    final canSignalGroup =
        processGroup && Platform.isLinux && pid > 1 && pid <= 0x7fffffff;
    process.kill(ProcessSignal.sigkill);
    // Signal the process group even if the leader already exited so lingering
    // descendants cannot survive timeout or cancellation.
    if (canSignalGroup) {
      _posixKill?.call(-pid, _sigKill);
    }
  }
}
