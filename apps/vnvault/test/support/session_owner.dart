import 'dart:io';

/// Run only under the disposable startup test. Let the OS release the lock
/// on exit, as it would after a launcher crash. No mount is created.
Future<void> main() async {
  final file = File('.session');
  if (!Directory.current.parent.path.contains('vnvault-startup-') ||
      !await file.exists() ||
      await file.length() != 0) {
    throw StateError('Use a disposable session test directory');
  }
  final handle = await file.open(mode: FileMode.append);
  await handle.lock(FileLock.exclusive, 0, 1);
  stdout.writeln('ready');
  await stdout.flush();
  await stdin.drain<void>();
  exit(await handle.length() == 0 ? 0 : 1);
}
