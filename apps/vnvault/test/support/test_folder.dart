import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The package's own git-ignored scratch root for test folders.
///
/// `flutter_tester` does not implement `Isolate.resolvePackageUriSync`, so walk
/// up from [Directory.current] to the `vnvault` package root (matching either
/// the package itself or `apps/vnvault`).
final Directory testTempRoot = _resolveTestTempRoot();

Directory _resolveTestTempRoot() {
  final sep = Platform.pathSeparator;
  final namePattern = RegExp(r'^name:\s*vnvault\s*$', multiLine: true);
  var dir = Directory.current.absolute;
  while (true) {
    final direct = File('${dir.path}${sep}pubspec.yaml');
    if (direct.existsSync() &&
        namePattern.hasMatch(direct.readAsStringSync())) {
      return Directory('${dir.path}${sep}build${sep}test-temp');
    }
    final nested = Directory('${dir.path}${sep}apps${sep}vnvault');
    final nestedPubspec = File('${nested.path}${sep}pubspec.yaml');
    if (nestedPubspec.existsSync() &&
        namePattern.hasMatch(nestedPubspec.readAsStringSync())) {
      return Directory('${nested.path}${sep}build${sep}test-temp');
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Unable to locate vnvault package root from ${Directory.current.path}',
  );
}

/// Returns a fresh folder under [testTempRoot] for the current test.
///
/// Call it before registering teardown hooks that hold open handles (for
/// example databases or child processes) so LIFO teardown releases handles
/// before deletion.
Directory testFolder([String prefix = 'vnvault-test-']) {
  final folder = _create(prefix);
  addTearDown(() => _delete(folder));
  return folder;
}

/// Returns a fresh folder guaranteed to live on a volume that supports
/// Windows 8.3 short names (using [Directory.systemTemp] on Windows because
/// workspace drives like GitHub Actions `D:\` often disable 8.3 creation).
///
/// Only use this in tests that explicitly verify Windows 8.3 short-name
/// alias handling; all other tests must use [testFolder].
Directory shortNameTestFolder([String prefix = 'vnvault-short-']) {
  final folder = Platform.isWindows
      ? Directory.systemTemp.createTempSync(prefix)
      : _create(prefix);
  addTearDown(() => _delete(folder));
  return folder;
}

/// Returns a fresh folder under [testTempRoot] for a whole suite or group.
Directory suiteFolder([String prefix = 'vnvault-suite-']) {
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
