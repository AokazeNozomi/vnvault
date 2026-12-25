import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../selkies_display.dart';
import 'game_supervisor.dart' show PinnedAgent, childSignal;

const watchdogFlag = '--vnvault-display-watchdog';
const _leaseMs = 8000;

// /proc/uptime is a shared Linux boot clock, including time spent asleep.
// Both processes see the same epoch. Truncating to 10 ms errs towards expiry.
int requestStartMs() {
  final uptime = File('/proc/uptime').readAsStringSync().split(' ').first;
  final parts = uptime.split('.');
  return int.parse(parts.first) * 1000 + int.parse(parts.last) * 10;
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
final class AgentWatchdog {
  AgentWatchdog(this._port, this._master);
  final int _port;
  final String _master;
  ServerSocket? _reservation;
  Process? _child;
  late final StreamIterator<String> _answers;
  late final void Function(ProcessSignal) _signal;
  Future<void> _sequence = Future.value();
  int? _lastRequest;
  bool _lost = false;
  bool _armed = false;
  bool get armed => _armed;

  Future<void> start() async {
    _reservation = await _reserve(_port, 'agent');
    const compiled = bool.fromEnvironment('dart.vm.product');
    final script = compiled
        ? watchdogFlag
        : (await Isolate.resolvePackageUri(
            Uri.parse('package:vnvault_host/src/agent_watchdog.dart'),
          ))!.toFilePath();
    final child = _child = await Process.start(
      Platform.resolvedExecutable,
      [script],
      includeParentEnvironment: false,
      environment: const {},
    );
    unawaited(child.stderr.drain<void>());
    unawaited(
      child.stdin.done.catchError((Object _) {
        _lost = true;
      }),
    );
    unawaited(child.exitCode.then<void>((_) => _lost = true));
    _answers = StreamIterator(
      child.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    _signal = childSignal(child.pid, pid);
    await _confirm(jsonEncode([pid, _port, _master]), startup: true);
  }

  // Heartbeats can overlap stop or startup. A failed or timed-out read is
  // terminal for this pipe. Never let a late answer confirm another command.
  Future<void> _confirm(String command, {bool startup = false}) =>
      _sequence = _sequence.then((_) async {
        if (_lost) throw StateError('Display watchdog exited');
        if (command.startsWith('poll ') && !_armed) return;
        _child!.stdin.writeln(command);
        if (!await _answers.moveNext().timeout(
              Duration(seconds: startup ? 5 : 2),
            ) ||
            _answers.current != 'ok') {
          throw StateError('Display watchdog unavailable');
        }
        if (command == 'clear') _armed = false;
      });

  Future<void> acknowledged(int started) async {
    if (_lost) throw StateError('Display watchdog exited');
    _lastRequest = started;
    if (_armed) await _confirm('poll $started');
  }

  Future<void> arm() async {
    if (_lost || _armed || _lastRequest == null) {
      throw StateError('No active broker lease');
    }
    await _confirm('arm $_lastRequest');
    _armed = true;
  }

  Future<void> supervise(int worker) => _confirm('worker $worker');

  Future<void> release() => _confirm('clear');

  Future<void> close() async {
    try {
      final child = _child;
      if (child == null) return;
      try {
        await _finish(child).timeout(const Duration(seconds: 3));
      } on TimeoutException {
        _signal(ProcessSignal.sigkill);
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
    await _answers.cancel();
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
          throw StateError('Unexpected watchdog response');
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
