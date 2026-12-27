import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/test_folder.dart';

void main() {
  final repoRoot = Directory.fromUri(
    Isolate.resolvePackageUriSync(Uri.parse('package:vnvault_server/'))!
        .resolve('../../..'),
  );

  final systemTempCreate = RegExp(
    r'Directory\.systemTemp\.createTemp(?:Sync)?',
  );
  final hardcodedDriveRoot = RegExp(
    r'''Directory\(\s*r?['"][A-Za-z]:[\\/]''',
  );
  final goldenMatcher = RegExp(r'\bmatchesGoldenFile\b');

  test('testFolder resolves under package build/test-temp', () {
    final normalized = p.normalize(testTempRoot.path);
    expect(
      p.split(normalized).join('/'),
      endsWith('apps/vnvault_server/build/test-temp'),
    );
  });

  test('tests avoid systemTemp creation, hard-coded drive roots and app goldens', () {
    final violations = <String>[];
    for (final parentName in ['apps', 'packages']) {
      final parent = Directory(p.join(repoRoot.path, parentName));
      if (!parent.existsSync()) continue;
      for (final pkg in parent.listSync().whereType<Directory>()) {
        final testDir = Directory(p.join(pkg.path, 'test'));
        if (!testDir.existsSync()) continue;
        final isApp =
            parentName == 'apps' &&
            (p.basename(pkg.path) == 'vnvault' ||
                p.basename(pkg.path) == 'vnvault_admin');
        for (final entity in testDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final relative = p
              .relative(entity.path, from: repoRoot.path)
              .replaceAll('\\', '/');
          final base = p.basename(entity.path);
          if (base == 'test_folder.dart' || base == 'test_policy_test.dart') {
            continue;
          }
          // Skip standalone CLI smoke binary that runs outside package test roots.
          if (relative == 'apps/vnvault_server/test/access_oidc_smoke.dart') {
            continue;
          }
          final content = entity.readAsStringSync();
          if (systemTempCreate.hasMatch(content)) {
            violations.add('$relative: uses Directory.systemTemp.createTemp');
          }
          if (hardcodedDriveRoot.hasMatch(content)) {
            violations.add('$relative: uses a hard-coded drive root');
          }
          if (isApp && goldenMatcher.hasMatch(content)) {
            violations.add('$relative: uses matchesGoldenFile in app tests');
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
