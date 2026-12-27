import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

/// Fields 3, 4 and 22 follow the last ')' in a procfs task name. The name
/// can contain parentheses, spaces and non-UTF8 bytes.
typedef ProcessStat = ({String state, int parent, String started});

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
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'close',
);
final _wait = _libc
    .lookupFunction<
      Int32 Function(Int32, Pointer<Int32>, Int32),
      int Function(int, Pointer<Int32>, int)
    >('waitpid');

/// Development and test harnesses run the standalone Dart source.
/// A compiled deployment invokes the same binary with [aotFlag].
Future<String> resolveHelperEntry(String aotFlag, String packageUri) async {
  const compiled = bool.fromEnvironment('dart.vm.product');
  if (compiled) return aotFlag;
  return (await Isolate.resolvePackageUri(Uri.parse(packageUri)))!.toFilePath();
}

void enableChildSubreaper() {
  const prSetChildSubreaper = 36;
  if (_prctl(prSetChildSubreaper, 1, 0, 0, 0) != 0) {
    throw StateError('Cannot supervise orphaned game processes');
  }
}

int openPidfd(int id) {
  if (Abi.current() != Abi.linuxX64) {
    throw UnsupportedError('The game supervisor requires Linux x86-64');
  }
  const pidfdOpen = 434;
  return _syscall(pidfdOpen, id, 0, 0, 0);
}

int sendPidfdSignal(int descriptor, int signal) {
  const pidfdSendSignal = 424;
  return _syscall(pidfdSendSignal, descriptor, signal, 0, 0);
}

int closeDescriptor(int descriptor) => _close(descriptor);

int waitChildNoHang(int id) {
  const noHang = 1;
  return _wait(id, nullptr, noHang);
}

// A task can exit either before opening procfs (ENOENT) or during read
// (ESRCH). Other errors must fail verification.
bool isProcessVanished(FileSystemException error) =>
    error.osError?.errorCode == 2 || error.osError?.errorCode == 3;

bool isProcessDead(ProcessStat stat) => const {'Z', 'X'}.contains(stat.state);

ProcessStat? readProcessStat(String path) {
  try {
    final line = File('$path/stat').readAsStringSync(encoding: latin1);
    final fields = line.substring(line.lastIndexOf(')') + 2).split(' ');
    return (
      state: fields[0],
      parent: int.parse(fields[1]),
      started: fields[19],
    );
  } on FileSystemException catch (error) {
    if (!isProcessVanished(error)) rethrow;
    return null;
  }
}

/// Linux records children against the thread that forked them.
Set<int> listChildPids(int parent) {
  final children = <int>{};
  try {
    for (final thread in Directory('/proc/$parent/task').listSync()) {
      try {
        final list = File('${thread.path}/children').readAsStringSync();
        for (final entry in list.split(' ')) {
          if (entry.isNotEmpty) children.add(int.parse(entry));
        }
      } on FileSystemException catch (error) {
        if (!isProcessVanished(error)) rethrow;
      }
    }
  } on FileSystemException catch (error) {
    if (!isProcessVanished(error)) rethrow;
  }
  return children;
}

/// Capture the child's birth and parent now. Recheck both on a PID descriptor
/// immediately before signaling, even if the original process has exited.
void Function(ProcessSignal) childSignal(int child, int parent) {
  final task = readProcessStat('/proc/$child');
  if (task == null || task.parent != parent || isProcessDead(task)) {
    throw StateError('Expected a live child process');
  }
  return (signal) => signalCheckedProcess(child, task, signal);
}

/// Use a descriptor to avoid signaling a recycled PID between verification
/// and delivery. An exiting or reparented task is checked on the next pass.
void signalCheckedProcess(int id, ProcessStat expected, ProcessSignal signal) {
  final descriptor = openPidfd(id);
  try {
    final current = readProcessStat('/proc/$id');
    if (current == null ||
        isProcessDead(current) ||
        current.parent != expected.parent ||
        current.started != expected.started) {
      return;
    }
    if (descriptor < 0 ||
        sendPidfdSignal(descriptor, signal.signalNumber) != 0) {
      if (readProcessStat('/proc/$id') == current) {
        throw StateError('Cannot signal game process');
      }
    }
  } finally {
    if (descriptor >= 0) closeDescriptor(descriptor);
  }
}
