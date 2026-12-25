import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

/// Run in a dedicated process that can never own unrelated applications.
/// A double-forked helper is reparented here even if it has called setsid().
/// The agent's private stdin pipe closes on agent death.
Future<void> main(List<String> command) => _supervise(command, local: false);

/// Local mode starts immediately. A bootstrapper may hand ownership to a
/// detached game, so wait for *all* descendants, or an explicit shutdown.
Future<void> runLocal(List<String> command) => _supervise(command, local: true);

Future<void> _supervise(List<String> command, {required bool local}) async {
  if (command.isEmpty || command.first.isEmpty) {
    throw ArgumentError('Supply a game executable');
  }
  const prSetChildSubreaper = 36;
  if (_prctl(prSetChildSubreaper, 1, 0, 0, 0) != 0) {
    throw StateError('Cannot supervise orphaned game processes');
  }
  // Check availability before launching anything. Never silently downgrade to
  // group-only signaling if the kernel, procfs or sandbox lacks these calls.
  final self = _open(pid);
  if (self < 0) throw StateError('Cannot open process descriptors');
  try {
    if (_send(self, 0) != 0 ||
        !File('/proc/$pid/task/$pid/children').existsSync() ||
        _children(pid).isNotEmpty) {
      throw StateError('Expected a dedicated Linux supervisor');
    }
  } finally {
    _close(self);
  }
  final events = StreamController<String>();
  void send(String command) {
    if (!events.isClosed) events.add(command);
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
    // The shell code is constant. All caller values are separate argv entries.
    // Stop before exec so the game cannot advance before the first attachment.
    final Process process;
    if (local) {
      try {
        process = await Process.start(command.first, command.sublist(1));
      } on ProcessException {
        // This is the only failure where the launcher can be sure there
        // was never a game. Do not expose the path or arguments.
        stdout.writeln('failed');
        exitCode = 1;
        return;
      }
    } else {
      process = await Process.start('/usr/bin/setsid', [
        '/bin/sh',
        '-c',
        r'kill -STOP "$$"; exec "$@"',
        'vnvault',
        ...command,
      ]);
    }
    final tree = _GameTree(process);
    Timer? check;
    try {
      unawaited(process.stdin.close());
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      unawaited(process.exitCode.then((_) => send(local ? 'check' : 'stop')));
      if (local) {
        stdout.writeln('ready');
      } else {
        await tree.ready();
        stdout.writeln(process.pid);
      }
      var empty = false;
      await for (final event in events.stream) {
        if (local) {
          if (event != 'check') break;
          final done = tree._live().isEmpty;
          if (done && empty) break;
          empty = done;
          check?.cancel();
          check = Timer(const Duration(milliseconds: 150), () => send('check'));
          continue;
        }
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
      check?.cancel();
      await tree.terminate();
    }
    if (local) stdout.writeln('stopped');
  } finally {
    unawaited(events.close());
    await input.cancel();
    for (final sub in signals) {
      await sub.cancel();
    }
  }
}

final _libc = DynamicLibrary.process();
final _prctl = _libc
    .lookupFunction<
      Int32 Function(Int32, VarArgs<(IntPtr, IntPtr, IntPtr, IntPtr)>),
      int Function(int, int, int, int, int)
    >('prctl');
// Ubuntu 22.04 has PID descriptors in its kernel but glibc 2.35 has no
// wrappers for them. Use the Linux x86-64 syscall ABI on this host target.
final _syscall = _libc
    .lookupFunction<
      IntPtr Function(IntPtr, VarArgs<(IntPtr, IntPtr, IntPtr, IntPtr)>),
      int Function(int, int, int, int, int)
    >('syscall');

int _open(int id) {
  if (Abi.current() != Abi.linuxX64) {
    throw UnsupportedError('The game supervisor requires Linux x86-64');
  }
  const pidfdOpen = 434;
  return _syscall(pidfdOpen, id, 0, 0, 0);
}

int _send(int descriptor, int signal) {
  const pidfdSendSignal = 424;
  return _syscall(pidfdSendSignal, descriptor, signal, 0, 0);
}

final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'close',
);
final _wait = _libc
    .lookupFunction<
      Int32 Function(Int32, Pointer<Int32>, Int32),
      int Function(int, Pointer<Int32>, int)
    >('waitpid');

/// Fields 3, 4 and 22 follow the last ')' in a procfs task name. The name
/// can contain parentheses, spaces and non-UTF8 bytes.
typedef _Stat = ({String state, int parent, String started});

// A task can exit either before opening procfs (ENOENT) or during read
// (ESRCH). Other errors must fail verification.
bool _vanished(FileSystemException error) =>
    error.osError?.errorCode == 2 || error.osError?.errorCode == 3;

_Stat? _stat(String path) {
  try {
    final line = File('$path/stat').readAsStringSync(encoding: latin1);
    final fields = line.substring(line.lastIndexOf(')') + 2).split(' ');
    return (
      state: fields[0],
      parent: int.parse(fields[1]),
      started: fields[19],
    );
  } on FileSystemException catch (error) {
    if (!_vanished(error)) rethrow;
    return null;
  }
}

/// Linux records children against the thread that forked them.
Set<int> _children(int parent) {
  final children = <int>{};
  try {
    for (final thread in Directory('/proc/$parent/task').listSync()) {
      try {
        final list = File('${thread.path}/children').readAsStringSync();
        for (final entry in list.split(' ')) {
          if (entry.isNotEmpty) children.add(int.parse(entry));
        }
      } on FileSystemException catch (error) {
        if (!_vanished(error)) rethrow;
      }
    }
  } on FileSystemException catch (error) {
    if (!_vanished(error)) rethrow;
  }
  return children;
}

bool _dead(_Stat stat) => const {'Z', 'X'}.contains(stat.state);

/// Capture the child's birth and parent now. Recheck both on a PID descriptor
/// immediately before signaling, even if the original process has exited.
void Function(ProcessSignal) childSignal(int child, int parent) {
  final task = _stat('/proc/$child');
  if (task == null || task.parent != parent || _dead(task)) {
    throw StateError('Expected a live child process');
  }
  return (signal) => _signal(child, task, signal);
}

/// Only the agent that started this watchdog can be signaled. Open the
/// descriptor before rechecking parentage so PID reuse cannot retarget it.
final class PinnedAgent {
  PinnedAgent(this._owner) : _fd = _open(_owner) {
    if (_owner <= 1 ||
        _fd < 0 ||
        _stat('/proc/self')?.parent != _owner ||
        File('/proc/self/exe').resolveSymbolicLinksSync() !=
            File('/proc/$_owner/exe').resolveSymbolicLinksSync() ||
        _send(_fd, 0) != 0) {
      close();
      throw StateError('Expected a supervised agent parent');
    }
  }

  final int _owner, _fd;
  ({int pid, String started})? _worker;

  void observeWorker(int id) {
    final task = _stat('/proc/$id');
    if (task == null || _dead(task)) return;
    if (task.parent != _owner) throw StateError('Unexpected game supervisor');
    _worker = (pid: id, started: task.started);
  }

  Future<void> terminate() async {
    // Closing the agent's pipes makes the game subreaper stop the whole tree.
    // Never signal the worker itself, which must remain alive to reap it.
    if (_send(_fd, ProcessSignal.sigkill.signalNumber) != 0 &&
        _stat('/proc/self')?.parent == _owner) {
      throw StateError('Could not stop the managed agent');
    }
    final worker = _worker;
    if (worker == null) return;
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 9)) {
      final process = _stat('/proc/${worker.pid}');
      if (process == null ||
          _dead(process) ||
          process.started != worker.started) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('Game shutdown could not be confirmed');
  }

  void close() {
    if (_fd >= 0) _close(_fd);
  }
}

/// Use a descriptor to avoid signaling a recycled PID between verification
/// and delivery. An exiting or reparented task will be checked on the next pass.
void _signal(int id, _Stat expected, ProcessSignal signal) {
  final fd = _open(id);
  try {
    final current = _stat('/proc/$id');
    if (current == null ||
        _dead(current) ||
        current.parent != expected.parent ||
        current.started != expected.started) {
      return;
    }
    if (fd < 0 || _send(fd, signal.signalNumber) != 0) {
      if (_stat('/proc/$id') == current) {
        throw StateError('Cannot signal game process');
      }
    }
  } finally {
    if (fd >= 0) _close(fd);
  }
}

final class _GameTree {
  _GameTree(this.leader);
  final Process leader;
  static const _tick = Duration(milliseconds: 10);

  Future<void> ready() async {
    for (var i = 0; i < 200; i++) {
      final stat = _stat('/proc/${leader.pid}');
      if (stat == null || _dead(stat) || stat.parent != pid) break;
      if (stat.state == 'T') return;
      await Future<void>.delayed(_tick);
    }
    throw StateError('Game did not stop before launch');
  }

  /// Traverse only descendants of this one-game subreaper. Re-scan after
  /// delivery to pick up late forks and helpers adopted from exiting parents.
  Map<int, _Stat> _live() {
    final result = <int, _Stat>{};
    final pending = [pid];
    while (pending.isNotEmpty) {
      final parent = pending.removeLast();
      for (final id in _children(parent)) {
        final info = _stat('/proc/$id');
        if (info == null || info.parent != parent) continue;
        if (_dead(info)) {
          if (id != leader.pid && parent == pid) {
            // Dart owns the foreground child's wait status. Reap only helpers.
            const noHang = 1;
            _wait(id, nullptr, noHang);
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
        final info = _stat(task.path);
        if (info != null && !_dead(info) && info.state != 'T') return false;
      }
      return true;
    } on FileSystemException catch (error) {
      if (!_vanished(error)) rethrow;
      return false;
    }
  }

  Future<void> transition({required bool pause}) async {
    final signal = pause ? ProcessSignal.sigstop : ProcessSignal.sigcont;
    var stable = false;
    for (var i = 0; i < 150; i++) {
      final live = _live();
      if (!live.containsKey(leader.pid)) {
        // A short command can complete between SIGCONT and the next scan.
        // The exit event still performs full tree cleanup. Never confirm a
        // pause without a live foreground process.
        if (!pause) return;
        break;
      }
      var complete = true;
      for (final task in live.entries) {
        if ((task.value.state == 'T') != pause) {
          complete = false;
          _signal(task.key, task.value, signal);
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
    final jobs = _live();
    for (final task in jobs.entries) {
      _signal(task.key, task.value, ProcessSignal.sigterm);
      if (task.value.state == 'T') {
        _signal(task.key, task.value, ProcessSignal.sigcont);
      }
    }
    final elapsed = Stopwatch()..start();
    var empty = false;
    while (elapsed.elapsed < const Duration(seconds: 5)) {
      final live = _live();
      if (empty && live.isEmpty) {
        await leader.exitCode.timeout(const Duration(seconds: 1));
        return;
      }
      empty = live.isEmpty;
      if (elapsed.elapsed >= const Duration(seconds: 2)) {
        for (final task in live.entries) {
          _signal(task.key, task.value, ProcessSignal.sigkill);
        }
      }
      await Future<void>.delayed(_tick);
    }
    throw StateError('Game descendants are still alive');
  }
}
