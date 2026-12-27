import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/src/saves/ludusavi_rules.dart';
import 'package:vnvault_client/src/saves/save_archive.dart';
import 'package:vnvault_client/src/saves/save_registry.dart';
import 'package:vnvault_client/src/saves/save_scanner.dart';
import 'package:vnvault_client/src/saves/windows_registry.dart';
import 'package:vnvault_client/src/storage_paths.dart';
import 'package:win32/win32.dart' as win;

import 'support/test_folder.dart';

final class _Registry implements SaveRegistry {
  final values = <String, Uint8List>{};
  String? reject;

  @override
  Future<Uint8List?> read(String key, String name) async {
    expect(key, r'Software\TestStudio\Example');
    return values[name];
  }

  @override
  Future<void> write(String key, String name, Uint8List? value) async {
    expect(key, r'Software\TestStudio\Example');
    if (reject == name) throw StateError('Access denied');
    if (value == null) {
      values.remove(name);
    } else {
      values[name] = Uint8List.fromList(value);
    }
  }
}

class _Remote {
  final records = <Map<String, dynamic>>[];
  final blocks = <String, Map<int, String>>{};
  bool damage = false;
  bool rejectDownload = false;

  Future<String> request(int game, String request) async {
    expect(game, 1);
    expect(request.length, lessThan(14000));
    final args = jsonDecode(request) as Map<String, dynamic>;
    final key = args['id'] as String?;
    switch (args['op']) {
      case 'history':
        return jsonEncode({
          'history': records.where((r) => r.containsKey('current')).toList(),
        });
      case 'begin':
        final id = sha256
            .convert(utf8.encode(records.length.toString()))
            .toString();
        records.add({
          ...args,
          'id': id,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        });
        blocks[id] = {};
        return jsonEncode({'id': id});
      case 'write':
        blocks[key]![args['part'] as int] = args['payload'] as String;
        return '{"ok":true}';
      case 'read':
        if (rejectDownload) throw StateError('Offline');
        final payload = blocks[key]![args['part'] as int]!;
        final bytes = base64Decode(payload);
        if (damage) bytes.last ^= 1;
        return jsonEncode({'payload': base64Encode(bytes)});
      case 'commit':
        final item = records.singleWhere((r) => r['id'] == key);
        final head = records.where((r) => r['current'] == true).firstOrNull;
        final valid = head?['id'] == item['parent'];
        if (valid && head != null) head['current'] = false;
        item['current'] = valid;
        item['conflict'] = !valid;
        return jsonEncode(item);
      default:
        throw StateError('Unknown operation');
    }
  }
}

void main() {
  late Directory temp;
  late Directory gameA;
  late Directory gameB;
  late SaveSync first;
  late SaveSync second;
  late _Remote remote;
  late File a;
  late File b;
  setUp(() async {
    temp = testFolder('vnvault-save-test-');
    gameA = await Directory(p.join(temp.path, 'a')).create();
    gameB = await Directory(p.join(temp.path, 'b')).create();
    a = File(p.join(gameA.path, 'Saves', 'main.sav'));
    b = File(p.join(gameB.path, 'Saves', 'main.sav'));
    remote = _Remote();
    first = SaveSync.withRequest(remote.request, 1, gameA.path);
    second = SaveSync.withRequest(remote.request, 1, gameB.path);
  });

  test('offline recovery checks are scoped to the standard profile', () async {
    await a.create(recursive: true);
    await a.writeAsString('incoming');
    await first.beforeLaunch();
    final state = await temp.createTemp('profiles-');
    SaveSync offline([String profile = 'default']) => SaveSync.withRequest(
      (_, _) async => fail('Unexpected RPC'),
      1,
      p.join(temp.path, 'absent-game'),
      config: SaveSyncConfig(stateDirectory: state.path, profile: profile),
    );
    await offline().checkRecovery();
    final managed = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      config: SaveSyncConfig(
        stateDirectory: state.path,
        verifyStorage: () async {
          if (state.listSync().any((e) => e.path.endsWith('.json.restore'))) {
            throw StateError('Storage unavailable');
          }
        },
      ),
    );
    await expectLater(managed.beforeLaunch(), throwsStateError);
    final marker = state.listSync().whereType<File>().single;
    expect(p.basename(marker.path), endsWith('.json.restore'));
    expect(await marker.readAsString(), hasLength(16));
    await expectLater(
      offline().checkRecovery(),
      throwsA(isA<SaveRecoveryRequired>()),
    );
    await offline('other').checkRecovery();
    expect(await b.exists(), isFalse);
  });

  group('private mount', () {
    late Link point;
    late Directory mount, game;
    late String owner, marker, windows;
    late File slot;

    setUp(() async {
      point = await Link(p.join(temp.path, 'run')).create(gameA.path);
      mount = Directory(point.path);
      owner = p.join(point.path, 'account');
      game = await Directory(p.join(owner, 'games', '1', 'release'))
          .create(recursive: true);
      marker = p.join(owner, 'sync', '1');
      windows = p.join(owner, 'prefixes', '1', 'profile');
      slot = File(p.join(game.path, 'Saves', 'slot.sav'));
    });

    SaveSync sync({
      SaveRequest? request,
      Future<void> Function()? verify,
      Future<void> Function()? cleanup,
      String? state,
      Map<String, String> locations = const {},
    }) => SaveSync.withRequest(
      request ?? remote.request,
      1,
      game.path,
      config: SaveSyncConfig(
        trustedMount: mount,
        verifyStorage: verify,
        verifyCleanup: cleanup,
        stateDirectory: state ?? marker,
        locations: locations,
        extraDirectories: const ['custom'],
      ),
    );

    Future<void> prepareRestore() async {
      await slot.create(recursive: true);
      await slot.writeAsString('original');
      final local = sync();
      await local.beforeLaunch();
      await local.afterExit();
      await second.beforeLaunch();
      final peer = File(p.join(gameB.path, 'Saves', 'slot.sav'));
      await peer.writeAsString('incoming');
      await second.afterExit();
    }

    List<String> contents(Directory folder) =>
        folder.listSync().map((entry) => p.basename(entry.path)).toList();

    for (final phase in ['staged', 'backed up', 'installed']) {
      test('locking after saves are $phase restores original files', () async {
        await prepareRestore();
        final state = (await Directory(marker).list().single) as File;
        final original = await state.readAsString();
        var locked = false;
        var draining = false;
        final managed = sync(
          verify: () async {
            final names = contents(slot.parent);
            final backup = names.any((s) => s.endsWith('.previous'));
            locked |= switch (phase) {
              'staged' => names.any((s) => s.endsWith('.part')),
              'backed up' => backup && !slot.existsSync(),
              _ => backup && slot.existsSync(),
            };
            if (locked) throw StateError('Locked');
          },
          cleanup: () async {
            draining = true;
          },
        );
        await expectLater(managed.beforeLaunch(), throwsStateError);
        expect(locked && draining, isTrue);
        expect(await slot.readAsString(), 'original');
        expect(contents(slot.parent), ['slot.sav']);
        expect(contents(Directory(marker)), [p.basename(state.path)]);
        expect(await state.readAsString(), original);
        await expectLater(managed.beforeLaunch(), throwsStateError);
        expect(remote.records, hasLength(2));
        await sync().beforeLaunch();
        expect(await slot.readAsString(), 'incoming');
      });
    }

    test('a local edit during staging survives a remote restore', () async {
      await prepareRestore();
      var interrupted = false;
      final managed = sync(
        verify: () async {
          if (!interrupted &&
              contents(slot.parent).any((s) => s.endsWith('.part'))) {
            interrupted = true;
            await slot.writeAsString('new local progress');
          }
        },
      );
      await expectLater(managed.beforeLaunch(), throwsA(isA<SaveConflict>()));
      expect(interrupted, isTrue);
      expect(await slot.readAsString(), 'new local progress');
      expect(contents(slot.parent), ['slot.sav']);
      await sync().checkRecovery();
      expect(remote.records, hasLength(2));
    });

    test('a concurrent edit during cleanup preserves both versions', () async {
      await prepareRestore();
      final managed = sync(
        verify: () async {
          if (slot.existsSync() &&
              contents(slot.parent).any((s) => s.endsWith('.previous'))) {
            await slot.writeAsString('new local progress');
            throw StateError('Locked');
          }
        },
        cleanup: () async {},
      );
      final blocked = throwsA(isA<SaveRecoveryRequired>());
      await expectLater(managed.beforeLaunch(), blocked);
      final backup = slot.parent.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.previous'),
      );
      expect(await backup.readAsString(), 'original');
      expect(await slot.readAsString(), 'new local progress');
      await expectLater(sync().checkRecovery(), blocked);
      await expectLater(sync().beforeLaunch(), blocked);
      expect(remote.records, hasLength(2));
    });

    test('locked marker publication removes the temporary marker', () async {
      await slot.create(recursive: true);
      await slot.writeAsString('original');
      var locked = false;
      final managed = sync(
        verify: () async {
          final dir = Directory(marker);
          if (dir.existsSync() &&
              contents(dir).any((s) => s.endsWith('.part'))) {
            locked = true;
          }
          if (locked) throw StateError('Locked');
        },
        cleanup: () async {},
      );
      await expectLater(managed.beforeLaunch(), throwsStateError);
      expect(locked, isTrue);
      expect(contents(Directory(marker)), isEmpty);
      expect(await slot.readAsString(), 'original');
    });

    test(
      'substitution prevents cleanup and journal blocks a partial re-sync',
      () async {
        await prepareRestore();
        final replacement = await temp.createTemp('other-volume-');
        final other = Directory(
          p.join(replacement.path, 'account', 'games', '1', 'release', 'Saves'),
        );
        await other.create(recursive: true);
        var lost = false;
        final managed = sync(
          verify: () async {
            final names = contents(slot.parent);
            if (!names.any((s) => s.endsWith('.previous'))) return;
            for (final name in names) {
              await File(p.join(other.path, name)).writeAsString('unrelated');
            }
            await point.delete();
            await point.create(replacement.path);
            lost = true;
            throw StateError('Detached');
          },
          cleanup: () async {
            if (lost) throw StateError('Not the same session');
          },
        );
        await expectLater(managed.beforeLaunch(), throwsStateError);
        expect(lost, isTrue);
        expect(contents(other), hasLength(2));
        for (final file in other.listSync().whereType<File>()) {
          expect(await file.readAsString(), 'unrelated');
        }
        await point.delete();
        await point.create(gameA.path);
        final backup = slot.parent.listSync().whereType<File>().singleWhere(
          (f) => f.path.endsWith('.previous'),
        );
        expect(await backup.readAsString(), 'original');
        expect(
          contents(Directory(marker)).any((s) => s.endsWith('.restore')),
          isTrue,
        );
        final blocked = throwsA(isA<SaveRecoveryRequired>());
        final offline = sync(request: (_, _) async => fail('Unexpected RPC'));
        await expectLater(offline.checkRecovery(), blocked);
        await expectLater(sync().beforeLaunch(), blocked);
        await expectLater(sync().keepLocal(), blocked);
        await expectLater(
          sync().restore(remote.records.first['id'] as String),
          blocked,
        );
        expect(remote.records, hasLength(2));
        expect(await backup.readAsString(), 'original');
      },
    );

    test('reserved scratch files never hide ordinary player files', () async {
      await slot.parent.create();
      const prefix = '.vnvault-restore-0123456789abcdef.slot.sav';
      for (final name in [
        'slot.part',
        'slot.previous',
        'slot.0123456789abcdef.previous',
        '$prefix.part',
      ]) {
        await File(p.join(slot.parent.path, name)).writeAsString(name);
      }
      expect((await sync().beforeLaunch())?.files, 3);
      final backup = await File(p.join(slot.parent.path, '$prefix.previous'))
          .writeAsString('retained');
      await expectLater(
        sync().beforeLaunch(),
        throwsA(isA<SaveRecoveryRequired>()),
      );
      expect(await backup.readAsString(), 'retained');
      expect(remote.records, hasLength(1));
    });

    test('sync and restore use the same verified junction', () async {
      await slot.create(recursive: true);
      await slot.writeAsString('first');
      final extra = await File(p.join(game.path, 'custom', 'data.bin'))
          .create(recursive: true);
      await extra.writeAsString('extra');
      final managed = sync();
      await managed.validateLocations();
      expect(await managed.additionalGameFiles(), ['custom/data.bin']);
      final initial = (await managed.beforeLaunch())!;
      expect(initial.files, 2);
      await slot.writeAsString('second');
      await extra.delete();
      final updated = (await managed.afterExit())!;
      expect(updated.parent, initial.id);
      final restored = await managed.restore(initial.id);
      expect(restored.parent, updated.id);
      expect(await slot.readAsString(), 'first');
      expect(await extra.readAsString(), 'extra');
      final pointer = (await Directory(marker).list().single) as File;
      final record =
          jsonDecode(await pointer.readAsString()) as Map<String, dynamic>;
      expect(record['id'], restored.id);
      await expectLater(
        SaveSync.withRequest(remote.request, 1, game.path).beforeLaunch(),
        throwsFormatException,
      );
    });

    test('rejects links below the mount and out-of-bounds locations', () async {
      final other = await gameB.createTemp('unrelated-');
      final stateLink = await Link(p.join(owner, 'sync')).create(other.path);
      await expectLater(sync().beforeLaunch(), throwsFormatException);
      await stateLink.delete();
      final savesLink = await Link(slot.parent.path).create(other.path);
      await expectLater(sync().beforeLaunch(), throwsFormatException);
      await savesLink.delete();
      await expectLater(
        sync(state: other.path).beforeLaunch(),
        throwsFormatException,
      );
      await expectLater(
        sync(locations: {'other': other.path}).validateLocations(),
        throwsFormatException,
      );
      expect(
        () => SaveSync.withRequest(
          remote.request,
          1,
          game.path,
          config: SaveSyncConfig(
            trustedMount: mount,
            windowsProfile: other.path,
          ),
        ),
        throwsArgumentError,
      );
      expect(await other.list().isEmpty, isTrue);
      expect(remote.records, isEmpty);
    });

    test('substituting the mount blocks exit and restore', () async {
      await slot.create(recursive: true);
      await slot.writeAsString('first');
      final managed = sync();
      final initial = (await managed.beforeLaunch())!;
      await point.delete();
      await point.create(gameB.path);
      await expectLater(managed.afterExit(), throwsFormatException);
      await expectLater(managed.restore(initial.id), throwsFormatException);
      expect(remote.records, hasLength(1));
      expect(await gameB.list().isEmpty, isTrue);
    });

    for (final replaced in [false, true]) {
      test(
        'cannot write to a ${replaced ? 'substituted' : 'detached'} volume after a download',
        () async {
          await b.create(recursive: true);
          await b.writeAsString('cloud');
          await second.beforeLaunch();
          final volume = await temp.createTemp('volume-');
          final account = await Directory(p.join(volume.path, 'account'))
              .create();
          final release = await Directory(p.join(account.path, 'game'))
              .create();
          var attached = true;
          final managed = SaveSync.withRequest(
            (id, body) async {
              final result = await remote.request(id, body);
              if ((jsonDecode(body) as Map<String, dynamic>)['op'] == 'read') {
                // Unmounting a FUSE filesystem leaves the path itself intact.
                await account.rename(p.join(temp.path, 'lost-account'));
                if (replaced) await account.create();
                attached = false;
              }
              return result;
            },
            1,
            release.path,
            config: SaveSyncConfig(
              trustedMount: volume,
              verifyStorage: () async {
                if (replaced && !attached) throw StateError('Detached');
              },
            ),
          );
          await expectLater(
            managed.beforeLaunch(),
            replaced ? throwsStateError : throwsFormatException,
          );
          expect(attached, isFalse);
          expect(await account.exists(), replaced);
          if (replaced) expect(await account.list().isEmpty, isTrue);
        },
      );
    }

    for (final event in ['write', 'commit']) {
      test(
        'losing the live volume on $event prevents a marker write',
        () async {
          await slot.create(recursive: true);
          await slot.writeAsString('progress');
          var attached = true;
          final managed = sync(
            request: (id, body) async {
              final result = await remote.request(id, body);
              if ((jsonDecode(body) as Map<String, dynamic>)['op'] == event) {
                attached = false;
              }
              return result;
            },
            verify: () async {
              if (!attached) throw StateError('Detached');
            },
          );
          await expectLater(managed.beforeLaunch(), throwsStateError);
          expect(attached, isFalse);
          expect(remote.records.single['current'] == true, event == 'commit');
          expect(await Directory(marker).exists(), isFalse);
        },
      );
    }

    for (final mapped in [false, true]) {
      test(
        '${mapped ? 'Ludusavi' : 'automatic'} Windows to Wine and back uses only the redirected profile',
        () async {
          const manifest = '''
Example:
  files:
    <winAppData>/Example/*.sav: {tags: [save], when: [{os: windows}]}
''';
          final prefix = p.join(owner, 'prefixes', 'wine');
          final wineGame = await Directory(p.join(owner, 'games', 'wine'))
              .create();
          SaveSync device(bool wine) {
            final directory = wine ? wineGame.path : game.path;
            return SaveSync.withRequest(
              remote.request,
              1,
              directory,
              config: SaveSyncConfig(
                trustedMount: mount,
                title: 'Example',
                prefix: wine ? prefix : null,
                windowsProfile: wine ? null : windows,
                rules: mapped
                    ? ludusaviRules(
                        manifest,
                        'Example',
                        directory,
                        windowsProfile: wine ? null : windows,
                        prefix: wine ? prefix : null,
                        allowWindowsProfile: wine,
                      )
                    : null,
              ),
            );
          }

          File progress(String home) =>
              File(p.join(home, 'AppData', 'Roaming', 'Example', 'slot.sav'));
          final local = await progress(windows).create(recursive: true);
          await local.writeAsString('from Windows');
          final wineFile = progress(
            p.join(prefix, 'drive_c', 'users', 'steamuser'),
          );
          final from = device(false);
          final to = device(true);
          final original = (await from.beforeLaunch())!;
          expect(original.files, 1);
          expect(await from.afterExit(), isNull);
          await to.beforeLaunch();
          expect(await wineFile.readAsString(), 'from Windows');
          await wineFile.writeAsString('from Wine');
          final updated = (await to.afterExit())!;
          expect(updated.parent, original.id);
          await from.beforeLaunch();
          expect(await local.readAsString(), 'from Wine');
          expect(await from.afterExit(), isNull);
          expect(remote.records, hasLength(2));
          await Directory(windows).rename(p.join(owner, 'saved-profile'));
          await Link(windows).create(gameB.path);
          await expectLater(from.beforeLaunch(), throwsFormatException);
          expect(await gameB.list().isEmpty, isTrue);
        },
      );
    }
  });

  test('sync and restore leave packaged data intact across a patch', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final files = {'game.exe': 'game', 'data/script': 'original'};
    server.listen((request) async {
      final index = int.parse(request.uri.pathSegments.last);
      request.response.write(files.values.elementAt(index));
      await request.response.close();
    });
    final installer = GameInstaller(
      root: gameA,
      webBase: Uri.parse('http://127.0.0.1:${server.port}'),
      authorization: () async => 'Bearer fixture',
    );
    Future<SaveSync> sync(Directory release) async => SaveSync.withRequest(
      remote.request,
      1,
      release.path,
      config: SaveSyncConfig(
        extraDirectories: const ['data'],
        packagedFiles: await installer.packagedFiles(1),
        stateDirectory: p.join(temp.path, 'state'),
      ),
    );
    Future<Directory> install(String patch) async {
      if (patch.isNotEmpty) files['data/script'] = 'patched';
      final receipt = <String, Object>{
        'version': 1,
        'id': 1,
        'patch': patch,
        'executable': 'game.exe',
        'files': [
          for (final file in files.entries)
            {
              'path': file.key,
              'size': file.value.length,
              'sha256': sha256.convert(utf8.encode(file.value)).toString(),
            },
        ],
      };
      receipt['build'] = sha256
          .convert(utf8.encode(jsonEncode(receipt)))
          .toString();
      final exe = await installer.install(
        jsonEncode(receipt),
        extraSaveFiles: (release, _) async =>
            (await sync(release)).additionalGameFiles(),
      );
      return exe.parent;
    }

    final original = await install('');
    await File(p.join(original.path, 'data', 'slot.bin'))
        .writeAsString('start');
    final initial = await sync(original);
    final snapshot = (await initial.beforeLaunch())!;
    expect(snapshot.files, 1);
    expect(await initial.afterExit(), isNull);
    final updated = await install('patch');
    final script = File(p.join(updated.path, 'data', 'script'));
    final slot = File(p.join(updated.path, 'data', 'slot.bin'));
    final patched = await sync(updated);
    expect((await patched.beforeLaunch())!.id, snapshot.id);
    expect(await slot.readAsString(), 'start');
    await slot.writeAsString('next');
    expect((await patched.afterExit())!.files, 1);
    await patched.restore(snapshot.id);
    expect(await slot.readAsString(), 'start');
    expect(await script.readAsString(), 'patched');
    await slot.writeAsString('local');
    expect((await patched.keepLocal()).files, 1);
    expect(await script.readAsString(), 'patched');
    final peer = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      config: const SaveSyncConfig(extraDirectories: ['data']),
    );
    await peer.beforeLaunch();
    expect(
      await File(p.join(gameB.path, 'data', 'slot.bin')).readAsString(),
      'local',
    );
    expect(await File(p.join(gameB.path, 'data', 'script')).exists(), isFalse);
  });

  for (final name in ['script', 'SCRIPT', 'script/child', 'textures']) {
    test('rejects incoming save overlapping packaged data/$name', () async {
      final legacy = SaveSync.withRequest(
        remote.request,
        1,
        gameA.path,
        config: const SaveSyncConfig(extraDirectories: ['data']),
      );
      final bad = File(p.join(gameA.path, 'data', name));
      await bad.create(recursive: true);
      await bad.writeAsString('untrusted');
      final snapshot = await legacy.keepLocal();
      final script = File(p.join(gameB.path, 'data', 'script'));
      await script.create(recursive: true);
      await script.writeAsString('patched');
      final patched = SaveSync.withRequest(
        remote.request,
        1,
        gameB.path,
        config: const SaveSyncConfig(
          extraDirectories: ['data'],
          packagedFiles: {'data/script', 'data/textures/intro'},
        ),
      );
      await expectLater(patched.beforeLaunch(), throwsFormatException);
      await expectLater(patched.restore(snapshot.id), throwsFormatException);
      expect(await script.readAsString(), 'patched');
      expect(
        await File(p.join(gameB.path, 'data', 'textures')).exists(),
        isFalse,
      );
      expect(remote.records, hasLength(1));
    });
  }

  test(
    'cross-device handoff, chunking, unchanged saves and rollback',
    () async {
      await a.create(recursive: true);
      final expected = Uint8List.fromList(List.generate(25000, (i) => i % 256));
      await a.writeAsBytes(expected);
      final original = (await first.beforeLaunch())!;
      expect(remote.blocks[original.id], hasLength(4));
      expect(await first.afterExit(), isNull);
      await second.beforeLaunch();
      expect(await b.readAsBytes(), expected);
      await b.writeAsString('continued');
      final next = (await second.afterExit())!;
      expect(next.parent, original.id);
      await first.beforeLaunch();
      expect(await a.readAsString(), 'continued');
      await first.afterExit();
      final restored = await first.restore(original.id);
      expect(restored.parent, next.id);
      expect(restored.digest, original.digest);
      expect(await a.readAsBytes(), expected);
      expect((await first.history()).where((e) => e.current), hasLength(1));
    },
  );

  test(
    'stale writes retain both histories until explicitly resolved',
    () async {
      expect(await first.beforeLaunch(), isNull);
      expect(await second.beforeLaunch(), isNull);
      await a.create(recursive: true);
      await b.create(recursive: true);
      await a.writeAsString('A');
      await b.writeAsString('B');
      final head = (await first.afterExit())!;
      await expectLater(second.afterExit(), throwsA(isA<SaveConflict>()));
      expect((await first.history()).singleWhere((s) => s.current).id, head.id);
      expect((await first.history()).singleWhere((s) => s.conflict).files, 1);
      expect(await b.readAsString(), 'B');
      await expectLater(second.beforeLaunch(), throwsA(isA<SaveConflict>()));
      expect(await second.history(), hasLength(2));
      await second.keepLocal();
      await first.beforeLaunch();
      expect(await a.readAsString(), 'B');
    },
  );

  test('restoring first preserves unsynced local data as a branch', () async {
    await a.create(recursive: true);
    await b.create(recursive: true);
    await a.writeAsString('selected');
    await b.writeAsString('unsynced');
    final picked = (await first.beforeLaunch())!;
    await second.restore(picked.id);
    expect(await b.readAsString(), 'selected');
    final branch = (await second.history()).singleWhere((s) => s.conflict);
    await second.restore(branch.id);
    expect(await b.readAsString(), 'unsynced');
  });

  test('a stale confirmation cannot replace a newer save', () async {
    final initiallyEmpty = await second.history();
    await a.create(recursive: true);
    await a.writeAsString('first');
    final firstSave = (await first.beforeLaunch())!;
    await b.create(recursive: true);
    await b.writeAsString('local');
    await expectLater(
      second.keepLocal(reviewedHistory: initiallyEmpty),
      throwsA(isA<SaveConflict>()),
    );
    final history = await second.history();
    await a.writeAsString('newer');
    final latest = (await first.afterExit())!;
    await expectLater(
      second.keepLocal(reviewedHistory: history),
      throwsA(isA<SaveConflict>()),
    );
    await expectLater(
      second.restore(firstSave.id, reviewedHistory: history),
      throwsA(isA<SaveConflict>()),
    );
    expect(await b.readAsString(), 'local');
    expect(await second.history(), hasLength(2));
    expect(
      (await second.history()).singleWhere((s) => s.current).id,
      latest.id,
    );
    final kept = await second.keepLocal(
      reviewedHistory: await second.history(),
    );
    expect(kept.parent, latest.id);
  });

  test(
    'a concurrent save during a current-version restore stops replacement',
    () async {
      await a.create(recursive: true);
      await a.writeAsString('first');
      final initial = (await first.beforeLaunch())!;
      final reviewing = SaveSync.withRequest(
        (game, body) async {
          final result = await remote.request(game, body);
          if ((jsonDecode(body) as Map<String, dynamic>)['op'] == 'read') {
            await a.writeAsString('newer');
            await first.afterExit();
          }
          return result;
        },
        1,
        gameB.path,
      );
      await expectLater(
        reviewing.restore(
          initial.id,
          reviewedHistory: await reviewing.history(),
        ),
        throwsA(isA<SaveConflict>()),
      );
      expect(await b.exists(), isFalse);
      await second.beforeLaunch();
      expect(await b.readAsString(), 'newer');
    },
  );

  test(
    'interrupted multi-block upload leaves local data and head intact',
    () async {
      await a.create(recursive: true);
      await a.writeAsString('first');
      final initial = (await first.beforeLaunch())!;
      await first.afterExit();
      final unstable = SaveSync.withRequest(
        (game, body) {
          final args = jsonDecode(body) as Map<String, dynamic>;
          if (args['op'] == 'write' && args['part'] == 1) {
            throw StateError('Offline');
          }
          return remote.request(game, body);
        },
        1,
        gameA.path,
      );
      const size = 25000;
      await unstable.beforeLaunch();
      await a.writeAsString('A' * size);
      await expectLater(unstable.afterExit(), throwsStateError);
      expect((await second.history()).single.id, initial.id);
      expect(await a.length(), size);
      await first.beforeLaunch();
      expect(
        (await second.history()).where((s) => s.current).single.parent,
        initial.id,
      );
      await second.beforeLaunch();
      expect(await b.readAsString(), 'A' * size);
    },
  );

  test('additional relative folders survive a second installation', () async {
    const folders = ['UserData/Slots', 'Progress'];
    SaveSync custom(Directory directory) => SaveSync.withRequest(
      remote.request,
      1,
      directory.path,
      config: const SaveSyncConfig(extraDirectories: folders),
    );
    final file = File(p.join(gameA.path, 'UserData', 'Slots', 'save01.sav'));
    await file.create(recursive: true);
    await file.writeAsString('saved');
    await custom(gameA).beforeLaunch();
    await custom(gameB).beforeLaunch();
    expect(
      await File(p.join(gameB.path, 'UserData', 'Slots', 'save01.sav'))
          .readAsString(),
      'saved',
    );
    await expectLater(
      SaveSync.withRequest(
        remote.request,
        1,
        gameB.path,
        config: const SaveSyncConfig(extraDirectories: ['Saves/Other']),
      ).validateLocations(),
      throwsArgumentError,
    );
  });

  test('corrupt and incomplete transfers never touch local data', () async {
    await a.create(recursive: true);
    await a.writeAsString('safe');
    await first.beforeLaunch();
    await second.beforeLaunch();
    await second.afterExit();
    await a.writeAsString('new');
    await first.afterExit();
    remote.damage = true;
    await expectLater(second.beforeLaunch(), throwsFormatException);
    remote.rejectDownload = true;
    await expectLater(second.beforeLaunch(), throwsStateError);
    expect(await b.readAsString(), 'safe');
  });

  test(
    'refuses traversal and renamed executable payloads even with valid hashes',
    () async {
      await a.create(recursive: true);
      await a.writeAsString('safe');
      final head = (await first.beforeLaunch())!;
      final bytes = base64Decode(remote.blocks[head.id]![0]!);
      for (final name in [
        'saves/../x.xx',
        'saves/main.exe',
        'saves/CON.test',
      ]) {
        final path = utf8.encode(name);
        final header = ByteData(8)
          ..setUint32(0, path.length)
          ..setUint32(4, 4);
        final candidate = [
          ...header.buffer.asUint8List(),
          ...path,
          ...bytes.sublist(bytes.length - 4),
        ];
        remote.blocks[head.id]![0] = base64Encode(candidate);
        remote.records.single
          ..['bytes'] = candidate.length
          ..['digest'] = sha256.convert(candidate).toString();
        await expectLater(second.beforeLaunch(), throwsFormatException);
        expect(await b.exists(), isFalse);
      }
      expect(
        () => SaveSync.withRequest(
          remote.request,
          1,
          gameA.path,
          config: const SaveSyncConfig(extraDirectories: ['../b']),
        ),
        throwsFormatException,
      );
    },
  );

  final profile = Platform.environment['VNVAULT_TEST_WINDOWS_PROFILE'];
  test(
    profile == null
        ? 'all supported Windows profile anchors sync through isolated prefixes'
        : 'native Windows profile anchors sync to an isolated Wine prefix',
    () async {
      if (profile != null) {
        // A misconfigured test process must never reach a player's profile.
        expect(Platform.isWindows, isTrue);
        expect(p.dirname(profile), Directory.systemTemp.path);
        expect(p.basename(profile), startsWith('vnvault-test-profile-'));
        expect(Platform.environment['USERPROFILE'], profile);
        expect(Platform.environment['APPDATA'], p.join(profile, 'Roaming'));
        expect(Platform.environment['LOCALAPPDATA'], p.join(profile, 'Local'));
      }
      const roots = {
        'winAppData': 'AppData/Roaming',
        'winLocalAppData': 'AppData/Local',
        'winLocalAppDataLow': 'AppData/LocalLow',
        'winDocuments': 'Documents',
      };
      final manifest = [
        'Example:',
        '  files:',
        for (final anchor in roots.keys)
          '    <$anchor>/Example/*.dat: {tags: [save]}',
        '    <base>/progress: {tags: [save]}',
      ].join('\n');
      SaveSync sync(Directory game, String name) => SaveSync.withRequest(
        remote.request,
        1,
        game.path,
        config: SaveSyncConfig(
          rules: ludusaviRules(
            manifest,
            'Example',
            game.path,
            prefix: name == 'from' && profile != null
                ? null
                : p.join(temp.path, name),
          ),
        ),
      );
      File slot(String name, String subfolder) => File(
        p.join(
          temp.path,
          name,
          'drive_c',
          'users',
          'steamuser',
          subfolder,
          'Example',
          'slot.dat',
        ),
      );
      for (final root in roots.entries) {
        final save = profile == null
            ? slot('from', root.value)
            : File(
                p.join(
                  profile,
                  switch (root.key) {
                    'winAppData' => 'Roaming',
                    'winLocalAppData' => 'Local',
                    _ => root.value,
                  },
                  'Example',
                  'slot.dat',
                ),
              );
        await save.create(recursive: true);
        await save.writeAsString(root.key);
      }
      await File(p.join(gameA.path, 'progress')).writeAsString('ready');
      final sender = sync(gameA, 'from');
      expect(await sender.additionalGameFiles(), ['progress']);
      expect((await sender.beforeLaunch())!.files, 5);
      await sync(gameB, 'to').beforeLaunch();
      for (final root in roots.entries) {
        expect(await slot('to', root.value).readAsString(), root.key);
      }
    },
  );

  test('glob and file rules leave unrelated neighboring files alone', () async {
    const manifest = '''
Example:
  files:
    <base>/progress.dat: {tags: [save]}
    <base>/Saves/slot?.sav: {tags: [save]}
    <base>/profiles/*/game*.sav: {tags: [save]}
    <base>/story: {tags: [save]}
    <base>/bad.dat: {tags: [save], when: [{store: steam}]}
    <base>/../outside: {tags: [save]}
    <winDocuments>/*.sav: {tags: [save]}
''';
    SaveSync create(Directory game) {
      final rules = ludusaviRules(manifest, 'Example', game.path);
      expect(rules.fileRuleCount, 4);
      expect(rules.filePatterns, [
        '<base>/progress.dat',
        '<base>/Saves/slot?.sav',
        '<base>/profiles/*/game*.sav',
        '<base>/story',
      ]);
      expect(rules.registryValueCount, 0);
      return SaveSync.withRequest(
        remote.request,
        1,
        game.path,
        config: SaveSyncConfig(rules: rules),
      );
    }

    final input = create(gameA);
    final output = create(gameB);
    final files = [
      'progress.dat',
      'Saves/slot1.sav',
      'profiles/A/game00.sav',
      'story/data/1',
    ];
    final other = [
      'bad.dat',
      'other.dat',
      'Saves/slot99.sav',
      'profiles/A/game.png',
    ];
    for (final path in [...files, ...other]) {
      final src = File(p.join(gameA.path, path));
      await src.create(recursive: true);
      await src.writeAsString(path);
    }
    for (final path in other) {
      final local = File(p.join(gameB.path, path));
      await local.create(recursive: true);
      await local.writeAsString('keep');
    }
    final uploaded = (await input.beforeLaunch())!;
    expect(uploaded.files, files.length);
    await output.beforeLaunch();
    for (final path in files) {
      expect(await File(p.join(gameB.path, path)).readAsString(), path);
    }
    for (final path in other) {
      expect(await File(p.join(gameB.path, path)).readAsString(), 'keep');
    }

    // A server cannot change a manifest-selected relative filename even if it
    // supplies a consistent hash and lengths.
    final bytes = base64Decode(remote.blocks[uploaded.id]![0]!);
    final payload = utf8
        .decode(bytes)
        .replaceFirst('/progress.dat', '/progress.txt');
    final edited = utf8.encode(payload);
    remote.blocks[uploaded.id]![0] = base64Encode(edited);
    remote.records.single['digest'] = sha256.convert(edited).toString();
    await output.afterExit();
    await expectLater(output.beforeLaunch(), throwsFormatException);
    expect(await File(p.join(gameB.path, 'progress.txt')).exists(), isFalse);
  });

  const registryKey = 'HKEY_CURRENT_USER/Software/TestStudio/Example';
  const combined = '''
Example:
  files:
    <base>/progress.sav: {tags: [save]}
  registry:
    HKEY_CURRENT_USER/Software/TestStudio/Example: {tags: [save]}
    HKEY_CURRENT_USER/Software/Microsoft/Example: {tags: [save]}
    HKEY_LOCAL_MACHINE/Software/TestStudio/Example: {tags: [save]}
    HKEY_CURRENT_USER/Software/TestStudio/Other: {tags: [save]}
''';
  test(
    'registry backup is opt-in and requires explicit title and name matches',
    () {
      final fake = _Registry();
      expect(
        () => ludusaviRules(
          combined,
          'Example',
          gameA.path,
          registryStore: fake,
          allowWindowsProfile: false,
          registryValues: const {
            registryKey: ['Progress'],
          },
        ),
        throwsUnsupportedError,
      );
      expect(
        ludusaviRules(combined, 'Example', gameA.path).registryValueCount,
        0,
      );
      for (final key in [
        'HKEY_CURRENT_USER/Software/Microsoft/Example',
        'HKEY_LOCAL_MACHINE/Software/TestStudio/Example',
        'HKEY_CURRENT_USER/Software/TestStudio/Other',
        'HKEY_CURRENT_USER/Software/Unexpected/Example',
        registryKey,
      ]) {
        expect(
          () => ludusaviRules(
            combined,
            'Example',
            gameA.path,
            registryStore: fake,
            registryValues: {
              key: [key == registryKey ? '*' : 'Score'],
            },
          ),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'registry and file restores roll back together on denied writes',
    () async {
      final src = _Registry();
      final dst = _Registry();
      SaveSync create(Directory game, _Registry registry) =>
          SaveSync.withRequest(
            remote.request,
            1,
            game.path,
            config: SaveSyncConfig(
              rules: ludusaviRules(
                combined,
                'Example',
                game.path,
                registryStore: registry,
                registryValues: const {
                  registryKey: ['Progress', 'Score'],
                },
              ),
            ),
          );
      final input = create(gameA, src);
      final output = create(gameB, dst);
      final local = File(p.join(gameA.path, 'progress.sav'));
      final target = File(p.join(gameB.path, 'progress.sav'));
      await local.writeAsString('new');
      src.values['Score'] = Uint8List.fromList([4, 5, 0, 0, 0]);
      src.values['Progress'] = Uint8List.fromList([3, 255, 2]);
      src.values['Unrelated'] = Uint8List.fromList([1, 65]);
      final cloud = (await input.beforeLaunch())!;
      expect(cloud.files, 3);
      await target.writeAsString('old');
      dst.values['Progress'] = Uint8List.fromList([3, 1]);
      dst.reject = 'Score';
      await expectLater(output.restore(cloud.id), throwsStateError);
      expect(await target.readAsString(), 'old');
      expect(dst.values['Progress'], [3, 1]);
      dst.reject = null;
      await output.restore(cloud.id);
      expect(await target.readAsString(), 'new');
      expect(dst.values['Progress'], [3, 255, 2]);
      expect(dst.values['Score'], [4, 5, 0, 0, 0]);
      expect(dst.values.containsKey('Unrelated'), isFalse);
      dst.values['Progress'] = Uint8List.fromList([2, 1, 2]);
      await expectLater(output.beforeLaunch(), throwsFormatException);
    },
  );

  test('file-only saves cannot delete an approved registry setting', () async {
    final fake = _Registry();
    fake.values['Progress'] = Uint8List.fromList([1, 65]);
    final from = SaveSync.withRequest(
      remote.request,
      1,
      gameA.path,
      config: SaveSyncConfig(
        rules: ludusaviRules(combined, 'Example', gameA.path),
      ),
    );
    final to = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      config: SaveSyncConfig(
        rules: ludusaviRules(
          combined,
          'Example',
          gameB.path,
          registryStore: fake,
          registryValues: const {
            registryKey: ['Progress'],
          },
        ),
      ),
    );
    await File(p.join(gameA.path, 'progress.sav')).writeAsString('data');
    final selected = (await from.beforeLaunch())!;
    await to.restore(selected.id);
    expect(fake.values['Progress'], [1, 65]);
    expect(
      await File(p.join(gameB.path, 'progress.sav')).readAsString(),
      'data',
    );
  });

  test('rejects symlink destinations before restoring', () async {
    await a.create(recursive: true);
    await a.writeAsString('protected');
    await first.beforeLaunch();
    await Link(b.parent.path).create(a.parent.path);
    await expectLater(second.beforeLaunch(), throwsFormatException);
    expect(await a.readAsString(), 'protected');
  }, skip: Platform.isWindows);

  test('SaveLocations deduplicates files by canonical path', () async {
    final savesDir = await Directory(p.join(gameA.path, 'Saves')).create();
    final slot = await File(p.join(savesDir.path, 'slot.sav'))
        .writeAsString('data');
    final locations = SaveLocations(
      {
        'first': SaveFileRule(savesDir.path),
        'second': SaveFileRule(p.join(savesDir.path, '.')),
        if (Platform.isWindows)
          'upper': SaveFileRule(savesDir.path.toUpperCase()),
      },
      const {},
      null,
      p.join(temp.path, 'marker.json'),
      PackagedFiles(gameA.path, const {}),
      StoragePaths(null),
    );
    final files = await locations.listFiles();
    expect(files.values.map((f) => p.canonicalize(f.path)).toList(), [
      p.canonicalize(slot.path),
    ]);
  });

  test('ludusaviRules matches dotted directories and rejects nested paths under extensionless files', () async {
    const manifest = '''
Example:
  files:
    <base>/com.studio.vn: {tags: [save]}
    <base>/Game v1.0: {tags: [save]}
    <base>/progress: {tags: [save]}
''';
    final rulesA = ludusaviRules(manifest, 'Example', gameA.path);
    final dotted = await File(p.join(gameA.path, 'com.studio.vn', 'slot1.sav'))
        .create(recursive: true);
    await dotted.writeAsString('dotted');
    final versioned = await File(p.join(gameA.path, 'Game v1.0', 'save.dat'))
        .create(recursive: true);
    await versioned.writeAsString('v1');
    final extless = await File(p.join(gameA.path, 'progress'))
        .writeAsString('flat');

    final syncA = SaveSync.withRequest(
      remote.request,
      1,
      gameA.path,
      config: SaveSyncConfig(rules: rulesA),
    );
    final uploaded = (await syncA.beforeLaunch())!;
    expect(uploaded.files, 3);
    await syncA.afterExit();

    final rulesB = ludusaviRules(manifest, 'Example', gameB.path);
    final syncB = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      config: SaveSyncConfig(rules: rulesB),
    );
    await syncB.beforeLaunch();
    expect(
      await File(p.join(gameB.path, 'com.studio.vn', 'slot1.sav'))
          .readAsString(),
      'dotted',
    );
    expect(
      await File(p.join(gameB.path, 'Game v1.0', 'save.dat')).readAsString(),
      'v1',
    );
    expect(await File(p.join(gameB.path, 'progress')).readAsString(), 'flat');

    // Pure rule rejects nested subpath when exactIsDirectory is false.
    final progressEntry = (rulesA as ParsedLudusaviRules).files.entries
        .singleWhere((e) => e.value.exact == 'progress');
    expect(
      progressEntry.value.matches('progress/evil.sav', exactIsDirectory: false),
      isFalse,
    );
    expect(
      progressEntry.value.matches('progress', exactIsDirectory: false),
      isTrue,
    );

    // Server tampering progress -> progress/evil.sav is rejected where progress is a file.
    final rawBytes = base64Decode(remote.blocks[uploaded.id]![0]!);
    final tampered = Uint8List.fromList(
      utf8.encode(
        utf8.decode(rawBytes).replaceFirst('/progress', '/progress/evil.sav'),
      ),
    );
    remote.blocks[uploaded.id]![0] = base64Encode(tampered);
    remote.records.single
      ..['bytes'] = tampered.length
      ..['digest'] = sha256.convert(tampered).toString();
    await expectLater(syncA.restore(uploaded.id), throwsFormatException);
    expect(await extless.readAsString(), 'flat');
  });

  test('SaveSync rejects overlapping in-flight mutations', () async {
    final gate = Completer<void>();
    final entered = Completer<void>();
    final guarded = SaveSync.withRequest(
      (id, body) async {
        if (!entered.isCompleted) entered.complete();
        await gate.future;
        return remote.request(id, body);
      },
      1,
      gameA.path,
    );
    final firstCall = guarded.beforeLaunch();
    await entered.future;
    await expectLater(guarded.beforeLaunch(), throwsStateError);
    await expectLater(guarded.keepLocal(), throwsStateError);
    await expectLater(guarded.restore('0' * 64), throwsStateError);
    await expectLater(guarded.afterExit(), throwsStateError);
    gate.complete();
    await firstCall;
  });

  test('sameRegistryValue uses direct byte equality', () {
    expect(sameRegistryValue(null, null), isTrue);
    expect(sameRegistryValue(null, Uint8List(0)), isFalse);
    final a = Uint8List.fromList([1, 65, 66]);
    expect(sameRegistryValue(a, a), isTrue);
    expect(sameRegistryValue(a, Uint8List.fromList([1, 65, 66])), isTrue);
    expect(sameRegistryValue(a, Uint8List.fromList([1, 65, 67])), isFalse);
    expect(sameRegistryValue(a, Uint8List.fromList([1, 65])), isFalse);
  });

  test('readSaveArchive counts UTF-8 bytes for CJK save filenames against maxSaveBytes', () async {
    final savesDir = Directory(p.join(gameA.path, 'Saves'));
    await savesDir.create();
    const fileName = '日本語セーブ.sav';
    const label = 'saves/$fileName';
    final utf16Length = label.length;
    final utf8Length = utf8.encode(label).length;
    expect(utf8Length, greaterThan(utf16Length));

    final file = File(p.join(savesDir.path, fileName));
    // Fits if measured with UTF-16 `.length`, overflows with UTF-8 byte count.
    final handle = await file.open(mode: FileMode.write);
    try {
      await handle.truncate(maxSaveBytes - utf16Length - 8);
    } finally {
      await handle.close();
    }

    final locations = SaveLocations(
      {'saves': SaveFileRule(savesDir.path)},
      const {},
      null,
      p.join(temp.path, 'marker.json'),
      PackagedFiles(gameA.path, const {}),
      StoragePaths(null),
    );
    await expectLater(
      readSaveArchive(locations),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Save snapshot too large',
        ),
      ),
    );
  });

  test('WindowsSaveRegistry round-trips HKCU temp key via win32 APIs', () async {
    final suffix = Random.secure().nextInt(1 << 30);
    final title = 'Run$suffix';
    const parentKey = r'Software\VNVaultTest';
    final subKey = '$parentKey\\$title';
    final manifestKey = 'HKEY_CURRENT_USER/Software/VNVaultTest/$title';
    final registry = WindowsSaveRegistry();

    // Missing key returns null on read and rejects write.
    expect(await registry.read(subKey, 'Slot'), isNull);
    await expectLater(
      registry.write(subKey, 'Slot', Uint8List.fromList([1, 65])),
      throwsStateError,
    );

    using((arena) {
      final phk = arena<Pointer>();
      final status = win.RegCreateKeyEx(
        win.HKEY_CURRENT_USER,
        arena.pcwstr(subKey),
        null,
        win.REG_OPTION_NON_VOLATILE,
        win.KEY_READ,
        nullptr,
        phk,
        nullptr,
      );
      expect(status, win.ERROR_SUCCESS);
      win.RegCloseKey(win.HKEY(phk.value));
    });
    try {
      final textBytes = utf8.encode('テスト save');
      final sz = Uint8List.fromList([1, ...textBytes]);
      final bin = Uint8List.fromList([3, 1, 2, 255]);
      final emptyBin = Uint8List.fromList([3]);
      final dword = Uint8List.fromList([4, 123, 0, 0, 0]);
      final untouched = Uint8List.fromList([1, ...utf8.encode('original')]);

      await registry.write(subKey, 'Slot', sz);
      await registry.write(subKey, 'Data', bin);
      await registry.write(subKey, 'Empty', emptyBin);
      await registry.write(subKey, 'Points', dword);
      await registry.write(subKey, 'Other', untouched);

      // Type mismatch must fail cleanly.
      await expectLater(
        registry.write(subKey, 'Slot', dword),
        throwsFormatException,
      );

      final rules = ludusaviRules(
        '$title:\n  registry:\n    $manifestKey: {tags: [save]}\n',
        title,
        gameA.path,
        registryStore: registry,
        registryValues: {
          manifestKey: ['Slot', 'Missing', 'Points', 'Data', 'Empty'],
        },
      );
      final sync = SaveSync.withRequest(
        remote.request,
        1,
        gameA.path,
        config: SaveSyncConfig(rules: rules),
      );
      final saved = await sync.keepLocal();
      expect(saved.files, 4);

      await registry.write(subKey, 'Slot', Uint8List.fromList([1, 65]));
      await registry.write(
        subKey,
        'Points',
        Uint8List.fromList([4, 0, 0, 0, 0]),
      );
      await registry.write(subKey, 'Data', Uint8List.fromList([3, 42, 42]));
      await registry.write(subKey, 'Empty', null);
      expect(await registry.read(subKey, 'Empty'), isNull);

      await sync.restore(saved.id);
      expect(await registry.read(subKey, 'Slot'), sz);
      expect(await registry.read(subKey, 'Points'), dword);
      expect(await registry.read(subKey, 'Data'), bin);
      expect(await registry.read(subKey, 'Empty'), emptyBin);
      expect(await registry.read(subKey, 'Other'), untouched);
    } finally {
      using((arena) {
        win.RegDeleteKey(win.HKEY_CURRENT_USER, arena.pcwstr(subKey));
        // Only removes VNVaultTest if empty (safe when tests run in parallel).
        win.RegDeleteKey(win.HKEY_CURRENT_USER, arena.pcwstr(parentKey));
      });
    }
  }, skip: !Platform.isWindows);
}
