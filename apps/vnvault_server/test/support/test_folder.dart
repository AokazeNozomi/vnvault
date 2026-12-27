import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// The package's own git-ignored scratch root for test folders.
///
/// Tests never use the system temp folder or `.dart_tool/`. The root is
/// resolved from the package itself so it does not depend on the working
/// directory.
final Directory testTempRoot = Directory.fromUri(
  Isolate.resolvePackageUriSync(Uri.parse('package:vnvault_server/'))!
      .resolve('../build/test-temp/'),
);

/// Returns a fresh folder under [testTempRoot] for the current test.
///
/// Call it before registering teardown hooks that hold open handles (for
/// example databases or child processes) so LIFO teardown releases handles
/// before deletion.
Directory testFolder([String prefix = 'vnvault-server-test-']) {
  final folder = _create(prefix);
  addTearDown(() => _delete(folder));
  return folder;
}

/// Returns a fresh folder under [testTempRoot] for a whole suite or group.
Directory suiteFolder([String prefix = 'vnvault-server-suite-']) {
  final folder = _create(prefix);
  tearDownAll(() => _delete(folder));
  return folder;
}

/// Polls [condition] until it returns true or [timeout] elapses.
Future<void> until(
  FutureOr<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  Duration interval = const Duration(milliseconds: 10),
  String? reason,
}) async {
  final watch = Stopwatch()..start();
  while (true) {
    if (await condition()) return;
    if (watch.elapsed >= timeout) {
      throw TimeoutException(
        reason ?? 'Timed out waiting for condition',
        timeout,
      );
    }
    await Future<void>.delayed(interval);
  }
}

Directory _create(String prefix) {
  testTempRoot.createSync(recursive: true);
  return testTempRoot.createTempSync(prefix);
}

/// Windows can keep a file locked briefly after its handle closes.
Future<void> _delete(Directory folder) async {
  for (var attempt = 0; ; attempt++) {
    try {
      if (folder.existsSync()) await folder.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 19) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
