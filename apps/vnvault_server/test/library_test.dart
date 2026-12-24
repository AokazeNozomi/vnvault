import 'dart:io';

import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/access.dart';
import 'package:vnvault_server/src/library/library_endpoint.dart';
import 'package:vnvault_server/src/library/scan.dart';

void main() {
  test('credentials fail closed and grant library reads only', () {
    const key = '0123456789abcdef0123456789abcdef';
    for (final invalid in [
      <String, String>{},
      {'API_KEY': 'short'},
      {'API_KEY': key, 'AUTH_MODE': 'external'},
      {'API_KEY': key, 'AUTH_MODE': 'oidc'},
      {'API_KEY': key, 'AUTH_MODE': 'unsupported'},
    ]) {
      expect(() => LibraryAccess.fromEnvironment(invalid), throwsStateError);
    }
    final access = LibraryAccess.fromEnvironment({'API_KEY': key});
    expect(access.check(''), isNull);
    expect(access.check('x' * 32), isNull);
    expect(access.check(key)!.scopes, {const Scope('library.read')});
    final endpoint = LibraryEndpoint();
    expect(endpoint.requireLogin, isTrue);
    expect(endpoint.requiredScopes, {const Scope('library.read')});
  });

  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('vnvault-test-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  Future<void> addFile(String name) async {
    await File('${root.path}/$name').create(recursive: true);
  }

  test(
    'keeps episodes separate and prefers a title match deterministically',
    () async {
      for (final name in [
        'English/Series/Episode 1/start.exe',
        'English/Series/Episode 2/start.exe',
        'JP/タイトル/aaa.exe',
        'JP/タイトル/タイトル.EXE',
        'Patches/Game/patcher.exe',
        'Patches/Game/start.exe',
        'English/Game/Unins000.exe',
        'English/Game/Setup.exe',
        'English/Game/Saves/test.exe',
        '.hidden/private/game.exe',
        'random.exe',
      ]) {
        await addFile(name);
      }
      final entries = await scan(root);
      expect(entries.map((entry) => entry.folder), [
        'English/Series/Episode 1',
        'English/Series/Episode 2',
        'JP/タイトル',
      ]);
      expect(entries.last.executable, 'タイトル.EXE');
      expect(entries.last.title, 'タイトル');
    },
  );
  test(
    'keeps games and episodes while ignoring bundled helper programs',
    () async {
      for (final name in [
        'English/Series/Config.exe',
        'English/Series/UnityCrashHandler64.exe',
        'English/Series/play.exe',
        'English/Series/Episode 2/Start.exe',
        'English/Series/lib/windows-i686/python.exe',
        'English/Series/node_modules/tool/test.exe',
        'English/Series/plugins/Sidecar.exe',
        'English/Series/Series_Data/Plugins/worker.exe',
        'English/Series/notification_helper.exe',
        'JP/Game/config.exe',
        'JP/Game/story.exe',
        'JP/Game/bin/7z.exe',
        'JP/Game/installers/vcredist2005_x64.exe',
        'JP/Game/assist/dxwebsetup.exe',
        'JP/Game/x64/7za.exe',
        'JP/Standalone/Game.exe',
      ]) {
        await addFile(name);
      }
      final entries = await scan(root);
      expect(
        [for (final e in entries) '${e.folder}/${e.executable}'],
        [
          'English/Series/play.exe',
          'English/Series/Episode 2/Start.exe',
          'JP/Game/story.exe',
          'JP/Standalone/Game.exe',
        ],
      );
    },
  );

  test('skips file and directory symlinks', () async {
    await addFile('Patches/other/game.exe');
    await Directory('${root.path}/game').create();
    await Link('${root.path}/game/start.exe')
        .create('${root.path}/Patches/other/game.exe');
    await Link('${root.path}/alias').create('${root.path}/Patches/other');
    expect(await scan(root), isEmpty);
  }, skip: Platform.isWindows);
}
