import 'dart:async';
import 'dart:io';

import 'session.dart';

/// The supplied foreground executable must stay in its own process group.
/// A dedicated container provides the outer lifetime and security boundary.
final class LinuxGame implements Game {
  LinuxGame._(this._process) {
    unawaited(_process.stdout.drain<void>());
    unawaited(_process.stderr.drain<void>());
    unawaited(_process.stdin.close());
    unawaited(_process.exitCode.then((_) => _exited = true));
  }

  final Process _process;
  bool _exited = false;
  int get id => _process.pid;
  Future<int> get exitCode => _process.exitCode;

  static Future<LinuxGame> start(
    List<String> command, {
    Map<String, String> environment = const {},
    String? workingDirectory,
  }) async {
    if (!Platform.isLinux ||
        command.isEmpty ||
        !command.first.startsWith('/')) {
      throw ArgumentError('Supply an absolute Linux executable path');
    }
    // Stop before exec so a title cannot advance before the first attachment.
    // The shell program is constant. All caller values are separate argv entries.
    final process = await Process.start(
      '/usr/bin/setsid',
      ['/bin/sh', '-c', r'kill -STOP "$$"; exec "$@"', 'vnvault', ...command],
      includeParentEnvironment: false,
      workingDirectory: workingDirectory,
      environment: {
        for (final key in [
          'PATH',
          'HOME',
          'USER',
          'LANG',
          'DISPLAY',
          'XAUTHORITY',
          'XDG_RUNTIME_DIR',
          'PULSE_SERVER',
          'WAYLAND_DISPLAY',
        ])
          if (Platform.environment[key] case final String value) key: value,
        ...environment,
      },
    );
    final game = LinuxGame._(process);
    try {
      await game._waitFor(stopped: true);
      return game;
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
      rethrow;
    }
  }

  // /proc fields 3 through 6 follow the last ')' of the executable name.
  // Never target the host's own process group or an arbitrary supplied PID.
  String? _state() {
    if (_exited || id <= 1) return null;
    try {
      final stat = File('/proc/$id/stat').readAsStringSync();
      final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      if (fields[2] != '$id' || fields[3] != '$id' || fields[0] == 'Z') {
        return null;
      }
      return fields.first;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _waitFor({required bool stopped}) async {
    for (var i = 0; i < 100 && !_exited; i++) {
      final current = _state();
      if (current != null && (current == 'T') == stopped) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('Game leader did not reach expected state');
  }

  void _signal(ProcessSignal signal) {
    if (_state() == null || !Process.killPid(-id, signal)) {
      throw StateError('Cannot signal game process group');
    }
  }

  @override
  Future<void> suspend() async {
    _signal(ProcessSignal.sigstop);
    await _waitFor(stopped: true);
  }

  @override
  Future<void> resume() async {
    _signal(ProcessSignal.sigcont);
    await _waitFor(stopped: false);
  }

  Future<void> stop() async {
    if (_state() == null) return;
    _signal(ProcessSignal.sigterm);
    if (_state() != null) _signal(ProcessSignal.sigcont);
    try {
      await exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      if (_state() != null) _signal(ProcessSignal.sigkill);
    }
  }
}
