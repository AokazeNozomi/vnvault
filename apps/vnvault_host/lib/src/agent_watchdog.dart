import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'linux_process.dart';
import 'selkies_display.dart';

const watchdogFlag = '--vnvault-display-watchdog';
const _leaseMs = 8000;

abstract interface class HostWatchdog {
  bool get armed;
  Future<void> start();
  Future<void> acknowledged(int started);
  Future<void> arm();
  Future<void> supervise(int worker);
  Future<void> release();
  Future<void> close();
}

// /proc/uptime is a shared Linux boot clock, including time spent asleep.
// Both processes see the same epoch. Truncating to 10 ms errs towards expiry.
int requestStartMs() {
  final uptime = File('/proc/uptime').readAsStringSync().split(' ').first;
  final parts = uptime.split('.');
  return int.parse(parts.first) * 1000 + int.parse(parts.last) * 10;
}

String _resolveExecutable(String path) => File(path).resolveSymbolicLinksSync();

/// Only the agent that started this watchdog can be signaled. Open the
/// descriptor before rechecking parentage so PID reuse cannot retarget it.
final class PinnedAgent {
  PinnedAgent(
    this._owner, {
    int Function(int pid) openPid = openPidfd,
    this._sendSignal = sendPidfdSignal,
    this._closeFd = closeDescriptor,
    this._readStat = readProcessStat,
    String Function(String path) resolveExecutable = _resolveExecutable,
  }) : _fd = openPid(_owner) {
    try {
      if (_owner <= 1 ||
          _fd < 0 ||
          _readStat('/proc/self')?.parent != _owner ||
          resolveExecutable('/proc/self/exe') !=
              resolveExecutable('/proc/$_owner/exe') ||
          _sendSignal(_fd, 0) != 0) {
        throw StateError('Expected a supervised agent parent');
      }
    } catch (_) {
      close();
      rethrow;
    }
  }

  final int _owner;
  final int Function(int descriptor, int signal) _sendSignal;
  final int Function(int descriptor) _closeFd;
  final ProcessStat? Function(String path) _readStat;
  int _fd;
  ({int pid, String started})? _worker;

  void observeWorker(int id) {
    final task = _readStat('/proc/$id');
    if (task == null || isProcessDead(task)) return;
    if (task.parent != _owner) throw StateError('Unexpected game supervisor');
    _worker = (pid: id, started: task.started);
  }

  Future<void> terminate() async {
    // Closing the agent's pipes makes the game subreaper stop the whole tree.
    // Never signal the worker itself, which must remain alive to reap it.
    if (_sendSignal(_fd, ProcessSignal.sigkill.signalNumber) != 0 &&
        _readStat('/proc/self')?.parent == _owner) {
      throw StateError('Could not stop the managed agent');
    }
    final worker = _worker;
    if (worker == null) return;
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 9)) {
      final process = _readStat('/proc/${worker.pid}');
      if (process == null ||
          isProcessDead(process) ||
          process.started != worker.started) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('Game shutdown could not be confirmed');
  }

  void close() {
    final descriptor = _fd;
    if (descriptor >= 0) {
      _fd = -1;
      _closeFd(descriptor);
    }
  }
}

// Abstract Linux sockets disappear on process exit. Neither a replacement
// agent nor a late cleanup can race an existing owner in this network namespace.
Future<ServerSocket> _reserve(int port, String role) => ServerSocket.bind(
  InternetAddress(
    '@vnvault-selkies-$port-$role',
    type: InternetAddressType.unix,
  ),
  0,
);

/// One private pipe per managed agent. A successful broker response renews
/// the deadline relative to the start of that request, never to receipt.
final class AgentWatchdog implements HostWatchdog {
  AgentWatchdog(
    this._port,
    this._master, {
    Future<ServerSocket> Function(int port, String role)? reserve,
    this._spawnProcess,
    void Function(ProcessSignal) Function(int child, int parent)? createSignal,
  }) : _reserveSocket = reserve ?? _reserve,
       _createSignal = createSignal ?? childSignal;
  final int _port;
  final String _master;
  final Future<ServerSocket> Function(int port, String role) _reserveSocket;
  final Future<Process> Function()? _spawnProcess;
  final void Function(ProcessSignal) Function(int child, int parent)
  _createSignal;
  ServerSocket? _reservation;
  Process? _child;
  StreamIterator<String>? _answers;
  void Function(ProcessSignal)? _signal;
  Future<void> _sequence = Future.value();
  int? _lastRequest;
  bool _lost = false;
  bool _armed = false;

  @override
  bool get armed => _armed;

  @override
  Future<void> start() async {
    _reservation = await _reserveSocket(_port, 'agent');
    final Process child;
    if (_spawnProcess case final spawn?) {
      child = await spawn();
    } else {
      final script = await resolveHelperEntry(
        watchdogFlag,
        'package:vnvault_host/src/agent_watchdog.dart',
      );
      child = await Process.start(
        Platform.resolvedExecutable,
        [script],
        includeParentEnvironment: false,
        environment: const {},
      );
    }
    _child = child;
    unawaited(child.stderr.drain<void>());
    unawaited(
      child.stdin.done.catchError((Object _) {
        _lost = true;
      }),
    );
    unawaited(child.exitCode.then<void>((_) => _lost = true));
    _signal = _createSignal(child.pid, pid);
    _answers = StreamIterator(
      child.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    await _confirm(jsonEncode([pid, _port, _master]), startup: true);
  }

  // Heartbeats can overlap stop or startup. A failed or timed-out read is
  // terminal for this pipe. Never let a late answer confirm another command.
  Future<void> _confirm(String command, {bool startup = false}) =>
      _sequence = _sequence.then((_) async {
        if (_lost) throw StateError('Display watchdog exited');
        if (command.startsWith('poll ') && !_armed) return;
        // Mark armed conservatively before sending so a timeout after the
        // watchdog reads 'arm' still clears the display token during shutdown.
        if (command.startsWith('arm ')) _armed = true;
        _child!.stdin.writeln(command);
        final answers = _answers;
        if (answers == null ||
            !await answers.moveNext().timeout(
                  Duration(seconds: startup ? 5 : 2),
                ) ||
            answers.current != 'ok') {
          throw StateError('Display watchdog unavailable');
        }
        if (command == 'clear') _armed = false;
      });

  @override
  Future<void> acknowledged(int started) async {
    if (_lost) throw StateError('Display watchdog exited');
    _lastRequest = started;
    if (_armed) await _confirm('poll $started');
  }

  @override
  Future<void> arm() async {
    if (_lost || _armed || _lastRequest == null) {
      throw StateError('No active broker lease');
    }
    await _confirm('arm $_lastRequest');
  }

  @override
  Future<void> supervise(int worker) => _confirm('worker $worker');

  @override
  Future<void> release() => _confirm('clear');

  @override
  Future<void> close() async {
    try {
      final child = _child;
      if (child == null) return;
      try {
        await _finish(child).timeout(const Duration(seconds: 3));
      } on TimeoutException {
        final signal = _signal;
        if (signal != null) {
          signal(ProcessSignal.sigkill);
        } else {
          child.kill(ProcessSignal.sigkill);
        }
        await child.exitCode.timeout(const Duration(seconds: 2));
        throw StateError('Display watchdog did not exit');
      }
    } finally {
      await _reservation?.close();
    }
  }

  Future<void> _finish(Process child) async {
    try {
      await child.stdin.close();
    } on IOException {
      // An already failed watchdog has closed the other end.
    }
    await _answers?.cancel();
    if (await child.exitCode != 0) {
      throw StateError('Display watchdog failed');
    }
  }
}

/// Run independently of the agent isolate and its process. The display is
/// untouched until a broker-authorized game arms the lease. EOF, malformed
/// input and expiry while armed all share the same cleanup path.
Future<void> main() async {
  unawaited(stdout.done.catchError((Object _) {}));
  final input = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  if (!await input.moveNext().timeout(const Duration(seconds: 8))) return;
  final config = jsonDecode(input.current) as List<dynamic>;
  final owner = PinnedAgent(config[0] as int);
  final port = config[1] as int;
  final display = SelkiesDisplay(port, config[2] as String);
  final lock = await _reserve(port, 'watchdog');
  int? deadline;
  try {
    stdout.writeln('ok');
    while (true) {
      final expires = deadline;
      final more = input.moveNext();
      if (expires == null) {
        if (!await more) break;
      } else {
        final remaining = expires - requestStartMs();
        if (remaining <= 0 ||
            !await more.timeout(
              Duration(milliseconds: remaining),
              onTimeout: () => false,
            ) ||
            requestStartMs() >= expires) {
          break;
        }
      }
      final words = input.current.split(' ');
      switch (words.first) {
        case 'arm' when expires == null:
        case 'poll' when expires != null:
          final request = int.parse(words[1]);
          final now = requestStartMs();
          deadline = request + _leaseMs;
          if (request > now || deadline <= now) return;
        case 'worker' when expires != null:
          owner.observeWorker(int.parse(words[1]));
        case 'clear' when expires != null:
          deadline = null;
        default:
          throw StateError('Unexpected watchdog command');
      }
      stdout.writeln('ok');
    }
  } finally {
    try {
      if (deadline != null) {
        await Future.wait([owner.terminate(), display.replaceToken(null)]);
      }
    } finally {
      display.close();
      owner.close();
      await input.cancel();
      await lock.close();
    }
  }
}
