import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'linux_proc.dart';

export 'linux_proc.dart' show childSignal;

/// Run in a dedicated process that can never own unrelated applications.
/// A double-forked helper is reparented here even if it has called setsid().
/// The agent's private stdin pipe closes on agent death.
Future<void> main(List<String> command) => _runManaged(command);

/// Local mode starts immediately. A bootstrapper may hand ownership to a
/// detached game, so wait for *all* descendants, or an explicit shutdown.
Future<void> runLocal(List<String> command) => _runLocal(command);

Future<void> _withSubreaper(
  List<String> command,
  Future<void> Function(
    StreamController<String> events,
    void Function(String message) send,
  )
  body,
) async {
  if (command.isEmpty || command.first.isEmpty) {
    throw ArgumentError('Supply a game executable');
  }
  enableChildSubreaper();
  // Check availability before launching anything. Never silently downgrade to
  // group-only signaling if the kernel, procfs or sandbox lacks these calls.
  final self = openPidfd(pid);
  if (self < 0) throw StateError('Cannot open process descriptors');
  try {
    if (sendPidfdSignal(self, 0) != 0 ||
        !File('/proc/$pid/task/$pid/children').existsSync() ||
        listChildPids(pid).isNotEmpty) {
      throw StateError('Expected a dedicated Linux supervisor');
    }
  } finally {
    closeDescriptor(self);
  }
  final events = StreamController<String>();
  void send(String message) {
    if (!events.isClosed) events.add(message);
  }

  void stop() => send('stop');
  // A dying launcher can close the reader while a reply is in flight.
  // stdout reports EPIPE asynchronously on done, outside the try/finally
  // below. Route it through normal shutdown so all descendants are reaped.
  unawaited(
    stdout.done.then<void>((_) => stop(), onError: (Object _) => stop()),
  );
  final input = stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(send, onDone: stop, onError: (Object _) => stop());
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) => stop()),
  ];
  try {
    await body(events, send);
  } finally {
    unawaited(events.close());
    await input.cancel();
    for (final subscription in signals) {
      await subscription.cancel();
    }
  }
}

void _attachProcessStreams(Process process, void Function() onExit) {
  unawaited(process.stdin.close());
  unawaited(process.stdout.drain<void>());
  unawaited(process.stderr.drain<void>());
  unawaited(process.exitCode.then((_) => onExit()));
}

Future<void> _runLocal(List<String> command) =>
    _withSubreaper(command, (events, send) async {
      final Process process;
      try {
        process = await Process.start(command.first, command.sublist(1));
      } on ProcessException {
        // This is the only failure where the launcher can be sure there
        // was never a game. Do not expose the path or arguments.
        stdout.writeln('failed');
        exitCode = 1;
        return;
      }
      final tree = _GameTree(process);
      Timer? check;
      try {
        _attachProcessStreams(process, () => send('check'));
        stdout.writeln('ready');
        var empty = false;
        await for (final event in events.stream) {
          if (event != 'check') break;
          final done = tree.live().isEmpty;
          if (done && empty) break;
          empty = done;
          check?.cancel();
          check = Timer(const Duration(milliseconds: 150), () => send('check'));
        }
      } finally {
        check?.cancel();
        await tree.terminate();
      }
      stdout.writeln('stopped');
    });

Future<void> _runManaged(List<String> command) =>
    _withSubreaper(command, (events, send) async {
      // The shell code is constant. All caller values are separate argv
      // entries. Stop before exec so the game cannot advance before the
      // first attachment.
      final process = await Process.start('/usr/bin/setsid', [
        '/bin/sh',
        '-c',
        r'kill -STOP "$$"; exec "$@"',
        'vnvault',
        ...command,
      ]);
      final tree = _GameTree(process);
      try {
        _attachProcessStreams(process, () => send('stop'));
        await tree.ready();
        stdout.writeln(process.pid);
        await for (final event in events.stream) {
          switch (event) {
            case 'pause':
              await tree.transition(pause: true);
            case 'resume':
              await tree.transition(pause: false);
            default:
              return;
          }
          stdout.writeln(event);
        }
      } finally {
        await tree.terminate();
      }
    });

final class _GameTree {
  _GameTree(this.leader);
  final Process leader;
  static const _tick = Duration(milliseconds: 10);

  Future<void> ready() async {
    for (var i = 0; i < 200; i++) {
      final stat = readProcessStat('/proc/${leader.pid}');
      if (stat == null || isProcessDead(stat) || stat.parent != pid) break;
      if (stat.state == 'T') return;
      await Future<void>.delayed(_tick);
    }
    throw StateError('Game did not stop before launch');
  }

  /// Traverse only descendants of this one-game subreaper. Re-scan after
  /// delivery to pick up late forks and helpers adopted from exiting parents.
  Map<int, ProcessStat> live() {
    final result = <int, ProcessStat>{};
    final pending = [pid];
    while (pending.isNotEmpty) {
      final parent = pending.removeLast();
      for (final id in listChildPids(parent)) {
        final info = readProcessStat('/proc/$id');
        if (info == null || info.parent != parent) continue;
        if (isProcessDead(info)) {
          if (id != leader.pid && parent == pid) {
            // Dart owns the foreground child's wait status. Reap only helpers.
            waitChildNoHang(id);
          }
        } else if (!result.containsKey(id)) {
          result[id] = info;
          pending.add(id);
        }
      }
    }
    return result;
  }

  bool _threadsPaused(int id) {
    try {
      for (final task in Directory('/proc/$id/task').listSync()) {
        final info = readProcessStat(task.path);
        if (info != null && !isProcessDead(info) && info.state != 'T') {
          return false;
        }
      }
      return true;
    } on FileSystemException catch (error) {
      if (!isProcessVanished(error)) rethrow;
      return false;
    }
  }

  Future<void> transition({required bool pause}) async {
    final signal = pause ? ProcessSignal.sigstop : ProcessSignal.sigcont;
    var stable = false;
    for (var i = 0; i < 150; i++) {
      final current = live();
      if (!current.containsKey(leader.pid)) {
        // A short command can complete between SIGCONT and the next scan.
        // The exit event still performs full tree cleanup. Never confirm a
        // pause without a live foreground process.
        if (!pause) return;
        break;
      }
      var complete = true;
      for (final task in current.entries) {
        if ((task.value.state == 'T') != pause) {
          complete = false;
          signalCheckedProcess(task.key, task.value, signal);
        } else if (pause && !_threadsPaused(task.key)) {
          complete = false;
        }
      }
      if (complete && stable) return;
      stable = complete;
      await Future<void>.delayed(_tick);
    }
    throw StateError('Game tree did not reach expected state');
  }

  Future<void> terminate() async {
    final jobs = live();
    for (final task in jobs.entries) {
      signalCheckedProcess(task.key, task.value, ProcessSignal.sigterm);
      if (task.value.state == 'T') {
        signalCheckedProcess(task.key, task.value, ProcessSignal.sigcont);
      }
    }
    final elapsed = Stopwatch()..start();
    var empty = false;
    while (elapsed.elapsed < const Duration(seconds: 5)) {
      final current = live();
      if (empty && current.isEmpty) {
        await leader.exitCode.timeout(const Duration(seconds: 1));
        return;
      }
      empty = current.isEmpty;
      if (elapsed.elapsed >= const Duration(seconds: 2)) {
        for (final task in current.entries) {
          signalCheckedProcess(task.key, task.value, ProcessSignal.sigkill);
        }
      }
      await Future<void>.delayed(_tick);
    }
    throw StateError('Game descendants are still alive');
  }
}
