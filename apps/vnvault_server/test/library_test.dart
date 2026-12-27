import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/auth/access.dart';
import 'package:vnvault_server/src/library/library_endpoint.dart';
import 'package:vnvault_server/src/library/metadata.dart';
import 'package:vnvault_server/src/library/scan.dart';

import 'support/test_folder.dart';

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
    root = testFolder('vnvault-test-');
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

  test('ignores all excluded build folders and non-portable names', () async {
    for (final name in [
      'save/a.exe',
      'logs/a.exe',
      'userdata/a.exe',
      'steamapps/a.exe',
      'steam_internal/a.exe',
      'compatdata/a.exe',
      'COM1/a.exe',
      'ValidGame/game.exe',
    ]) {
      await addFile(name);
    }
    final entries = await scan(root);
    expect(entries.map((entry) => entry.folder), ['ValidGame']);
  });

  test('does not skip Patchwork.exe while still skipping helper binaries', () async {
    for (final name in [
      'Patchwork/Patchwork.exe',
      'Patchwork/Unins000.exe',
      'Patchwork/Setup.exe',
      'Patchwork/Patcher.exe',
      'Patchwork/Installer.exe',
      'Patchwork/Updater.exe',
      'Patchwork/CrashReporter.exe',
    ]) {
      await addFile(name);
    }
    final entries = await scan(root);
    expect(entries.map((entry) => entry.executable), ['Patchwork.exe']);
  });

  test('loadProviderDetails fetches distinct VNDB IDs concurrently without poisoning retry', () async {
    final inFlight = <String>{};
    final retryAfter = <String, DateTime>{};
    final v1Started = Completer<void>();
    final v2Started = Completer<void>();
    final releaseV1 = Completer<void>();
    final releaseV2 = Completer<void>();
    var v1Calls = 0;

    final first = loadProviderDetails(
      entryId: 1,
      vndbId: 'v1',
      readCache: (_) async => null,
      fetchDetails: (id) async {
        if (id == 'v1') {
          v1Calls++;
          if (!v1Started.isCompleted) v1Started.complete();
          await releaseV1.future;
        } else {
          if (!v2Started.isCompleted) v2Started.complete();
          await releaseV2.future;
        }
        return {'id': id, 'title': 'Title $id'};
      },
      readCurrentVndbId: (entryId) async => entryId == 1 ? 'v1' : 'v2',
      inFlight: inFlight,
      retryAfter: retryAfter,
    );

    await v1Started.future;
    // Contention on the same ID returns fallback without recording retry.
    final contended = await loadProviderDetails(
      entryId: 1,
      vndbId: 'v1',
      readCache: (_) async => null,
      fetchDetails: (_) async => throw StateError('must not run'),
      readCurrentVndbId: (_) async => 'v1',
      inFlight: inFlight,
      retryAfter: retryAfter,
    );
    expect(jsonDecode(contended), {'id': 'v1'});
    expect(retryAfter.containsKey('v1'), isFalse);

    // Distinct ID runs in parallel while v1 is still in flight.
    final second = loadProviderDetails(
      entryId: 2,
      vndbId: 'v2',
      readCache: (_) async => null,
      fetchDetails: (id) async {
        if (!v2Started.isCompleted) v2Started.complete();
        await releaseV2.future;
        return {'id': id, 'title': 'Title $id'};
      },
      readCurrentVndbId: (_) async => 'v2',
      inFlight: inFlight,
      retryAfter: retryAfter,
    );
    await v2Started.future;
    releaseV1.complete();
    releaseV2.complete();
    expect(jsonDecode(await first), {'id': 'v1', 'title': 'Title v1'});
    expect(jsonDecode(await second), {'id': 'v2', 'title': 'Title v2'});
    expect(v1Calls, 1);
    expect(inFlight, isEmpty);

    // A real failure records retryAfter backoff.
    final now = DateTime.utc(2026, 1, 1);
    final failed = await loadProviderDetails(
      entryId: 3,
      vndbId: 'v3',
      readCache: (_) async => null,
      fetchDetails: (_) async => throw StateError('boom'),
      readCurrentVndbId: (_) async => 'v3',
      inFlight: inFlight,
      retryAfter: retryAfter,
      clock: () => now,
    );
    expect(jsonDecode(failed), {'id': 'v3'});
    expect(retryAfter['v3'], now.add(const Duration(minutes: 5)));
  });
}
