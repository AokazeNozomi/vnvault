import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/src/storage_paths.dart';

String manifest(Map<String, String> contents) {
  final message = <String, Object>{
    'version': 1,
    'id': 5,
    'patch': '',
    'executable': 'game.exe',
    'files': [
      for (final e in contents.entries)
        {
          'path': e.key,
          'size': utf8.encode(e.value).length,
          'sha256': sha256.convert(utf8.encode(e.value)).toString(),
        },
    ],
  };
  message['build'] = sha256
      .convert(utf8.encode(jsonEncode(message)))
      .toString();
  return jsonEncode(message);
}

void main() {
  late Directory root;
  late GameInstaller installer;
  late HttpServer server;
  late List<String> files;
  late List<String> hits;
  late bool redirect;
  late int throttles;
  Completer<void>? stall;
  var stallBeforeHeaders = false;
  setUp(() async {
    stall = null;
    stallBeforeHeaders = false;
    root = await Directory.systemTemp.createTemp('installer-');
    files = ['abcdef', 'text'];
    hits = [];
    redirect = false;
    throttles = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      final headers = request.headers;
      expect(
        headers.value(HttpHeaders.authorizationHeader),
        'Bearer credential',
      );
      final index = request.uri.pathSegments.last;
      final range = headers.value(HttpHeaders.rangeHeader);
      hits.add('$index/${range ?? ""}');
      if (throttles > 0) {
        throttles--;
        response.statusCode = 429;
        response.headers.set(HttpHeaders.retryAfterHeader, '0');
        return response.close();
      }
      if (redirect) {
        response.statusCode = 302;
        response.headers.set(HttpHeaders.locationHeader, '/redirected');
        return response.close();
      }
      final body = files[int.parse(index)];
      final offset = range == null
          ? 0
          : int.parse(range.substring(6, range.length - 1));
      if (offset > 0) {
        response.statusCode = 206;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $offset-${body.length - 1}/${body.length}',
        );
      }
      expect(
        headers.value(HttpHeaders.ifMatchHeader),
        matches(RegExp(r'^"[a-f0-9]{64}"$')),
      );
      final hold = stall;
      if (hold != null) {
        if (stallBeforeHeaders) {
          await hold.future;
          await response.close();
          return;
        }
        response.bufferOutput = false;
        response.contentLength = body.length;
        response.add(body.substring(0, 2).codeUnits);
        await response.flush();
        await hold.future;
        try {
          response.write(body.substring(2));
          await response.close();
        } on IOException {
          // The cancelled transfer should close the connection.
        }
        return;
      }
      response.write(body.substring(offset));
      await response.close();
    });
    installer = GameInstaller(
      root: root,
      webBase: Uri.parse('http://127.0.0.1:${server.port}'),
      authorization: () async => 'Bearer credential',
    );
  });
  tearDown(() async {
    stall?.complete();
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  GameInstaller at(
    Directory folder, {
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    Future<String?> Function()? authorization,
  }) => GameInstaller(
    root: folder,
    trustedMount: trustedMount,
    verifyStorage: verifyStorage,
    verifyCleanup: verifyCleanup,
    webBase: installer.webBase,
    authorization: authorization ?? installer.authorization,
  );

  test(
    'a redirected install root cannot expose or modify another profile',
    () async {
      final outside = await root.createTemp('other-');
      final original = at(outside);
      final base = manifest({'game.exe': 'abcdef'});
      await original.install(base);
      files[0] = 'new';
      final update = manifest({'game.exe': 'new'});
      final active = await original.install(update);
      await active.writeAsString('damaged');
      hits.clear();
      final profile = await root.createTemp('profile-');
      final link = await Link('${profile.path}/games').create(outside.path);
      final redirected = at(Directory('${link.path}/'));
      await expectLater(redirected.executable(5), throwsFormatException);
      await expectLater(redirected.packagedFiles(5), throwsFormatException);
      await expectLater(redirected.currentBuild(5), throwsFormatException);
      await expectLater(redirected.rollback(5), throwsFormatException);
      await expectLater(redirected.install(update), throwsFormatException);
      await expectLater(redirected.install(base), throwsFormatException);
      expect(await original.currentBuild(5), GameInstaller.buildId(update));
      expect(await active.readAsString(), 'damaged');
      expect(hits, isEmpty);
    },
  );

  test(
    'missing games directory cannot be created beneath a linked ancestor',
    () async {
      final outside = await root.createTemp('unrelated-');
      final linked = await Link('${root.path}/profile').create(outside.path);
      final redirected = at(Directory('${linked.path}/missing/games'));
      await expectLater(redirected.currentBuild(5), throwsFormatException);
      await expectLater(
        redirected.install(manifest({'game.exe': 'abcdef'})),
        throwsFormatException,
      );
      expect(await outside.list().isEmpty, isTrue);
      expect(hits, isEmpty);
    },
  );

  test(
    'only the verified mount may redirect, never a profile below it',
    () async {
      final volume = await root.createTemp('volume-');
      final outside = await root.createTemp('outside-');
      final mounted = await Link('${root.path}/mount').create(volume.path);
      final mount = Directory(mounted.path);
      final profile = await Directory('${volume.path}/account').create();
      final folder = Directory('${mount.path}/account/games');
      final private = at(folder, trustedMount: mount);
      final base = manifest({'game.exe': 'abcdef'});
      expect(await (await private.install(base)).readAsString(), 'abcdef');
      expect(await private.currentBuild(5), GameInstaller.buildId(base));
      hits.clear();

      await expectLater(
        at(
          Directory('${outside.path}/games'),
          trustedMount: mount,
        ).install(base),
        throwsFormatException,
      );
      await profile.rename('${volume.path}/saved');
      await Link(profile.path).create(outside.path);
      await expectLater(private.currentBuild(5), throwsFormatException);
      await expectLater(private.install(base), throwsFormatException);
      await mounted.delete();
      await expectLater(private.install(base), throwsFormatException);
      expect(await mount.exists(), isFalse);
      await mounted.create(outside.path);
      await expectLater(private.currentBuild(5), throwsFormatException);
      await expectLater(private.install(base), throwsFormatException);
      expect(await outside.list().isEmpty, isTrue);
      expect(hits, isEmpty);
    },
  );

  for (final phase in ['download', 'pointer']) {
    test(
      'locking during $phase drops the release but preserves resumable data',
      () async {
        final profile = await root.createTemp('account-');
        final games = Directory('${profile.path}/games');
        final game = Directory('${games.path}/5');
        final pointer = File('${game.path}/next.json');
        var locked = false;
        var cleaned = false;
        var interrupt = false;
        final managed = at(
          games,
          trustedMount: root,
          verifyStorage: () async {
            if (interrupt && phase == 'pointer' && pointer.existsSync()) {
              locked = true;
            }
            if (locked) throw StateError('Locked');
          },
          verifyCleanup: () async {
            cleaned |= locked;
          },
        );
        final original = await managed.install(
          manifest({'game.exe': 'abcdef'}),
        );
        files[0] = 'new';
        final update = manifest({'game.exe': 'new'});
        interrupt = true;
        await expectLater(
          managed.install(
            update,
            onProgress: (n, total) {
              if (phase == 'download' && n == total) locked = true;
            },
          ),
          throwsStateError,
        );
        expect(locked && cleaned, isTrue);
        expect(await pointer.exists(), isFalse);
        final releases = game.listSync().whereType<Directory>().where(
          (item) => p.basename(item.path).startsWith('release-'),
        );
        expect(p.equals(releases.single.path, original.parent.path), isTrue);
        final cache = File(
          '${game.path}/pending-${GameInstaller.buildId(update)}/0',
        );
        expect(await cache.readAsString(), 'new');
        await expectLater(managed.install(update), throwsStateError);
        interrupt = locked = false;
        expect((await managed.executable(5))?.path, original.path);
        expect(await (await managed.install(update)).readAsString(), 'new');
        expect(hits, ['0/', '0/']);
        expect(await cache.exists(), isFalse);
      },
    );
  }

  test(
    'a lock while activating rollback restores both previous save trees',
    () async {
      final first = await installer.install(manifest({'game.exe': 'abcdef'}));
      final priorSave = await File('${first.parent.path}/Saves/slot.sav')
          .create(recursive: true);
      await priorSave.writeAsString('old');
      files[0] = 'new';
      final current = await installer.install(manifest({'game.exe': 'new'}));
      final currentSave = File('${current.parent.path}/Saves/slot.sav');
      await currentSave.writeAsString('latest');
      final game = current.parent.parent;
      final pending = File('${game.path}/next.json');
      var cleaned = false;
      final interrupted = at(
        root,
        verifyStorage: () async {
          if (pending.existsSync()) throw StateError('Locked');
        },
        verifyCleanup: () async {
          cleaned = true;
        },
      );
      await expectLater(interrupted.rollback(5), throwsStateError);
      expect(cleaned, isTrue);
      expect(await pending.exists(), isFalse);
      expect((await installer.executable(5))?.path, current.path);
      expect(await priorSave.readAsString(), 'old');
      expect(await currentSave.readAsString(), 'latest');
      expect(
        game
            .listSync()
            .map((item) => p.basename(item.path))
            .where(
              (name) =>
                  name.startsWith('restore-') ||
                  name.startsWith('prior-saves-'),
            ),
        isEmpty,
      );
    },
  );

  test(
    'a concurrent edit during rollback preserves both inactive versions',
    () async {
      final first = await installer.install(manifest({'game.exe': 'abcdef'}));
      final priorSave = await File('${first.parent.path}/Saves/slot.sav')
          .create(recursive: true);
      await priorSave.writeAsString('old');
      files[0] = 'new';
      final current = await installer.install(manifest({'game.exe': 'new'}));
      final currentSave = File('${current.parent.path}/Saves/slot.sav');
      await currentSave.writeAsString('latest');
      final game = current.parent.parent;
      final pending = File('${game.path}/next.json');
      final interrupted = at(
        root,
        verifyStorage: () async {
          if (pending.existsSync()) {
            await priorSave.writeAsString('new local progress');
            throw StateError('Locked');
          }
        },
        verifyCleanup: () async {},
      );
      await expectLater(
        interrupted.rollback(5),
        throwsA(isA<SaveRecoveryRequired>()),
      );
      expect(await pending.exists(), isFalse);
      expect((await installer.executable(5))?.path, current.path);
      expect(await priorSave.readAsString(), 'new local progress');
      expect(await currentSave.readAsString(), 'latest');
      final backup = game.listSync().whereType<Directory>().singleWhere(
        (dir) => p.basename(dir.path).startsWith('prior-saves-'),
      );
      expect(await File('${backup.path}/Saves/slot.sav').readAsString(), 'old');
    },
  );

  test(
    'updates refuse orphaned restore backups without migrating staging data',
    () async {
      final first = await installer.install(manifest({'game.exe': 'abcdef'}));
      final folder = await Directory('${first.parent.path}/Saves').create();
      final base = '${folder.path}/.vnvault-restore-0123456789abcdef.slot.sav';
      final backup = await File('$base.previous').writeAsString('old');
      await File('$base.part').writeAsString('partial');
      await File('${folder.path}/ordinary.previous')
          .writeAsString('legitimate');
      files[0] = 'new';
      final update = manifest({'game.exe': 'new'});
      await expectLater(
        installer.install(update),
        throwsA(isA<SaveRecoveryRequired>()),
      );
      expect((await installer.executable(5))?.path, first.path);
      expect(await backup.readAsString(), 'old');
      await backup.rename('${folder.path}/slot.sav');
      final installed = await installer.install(update);
      final names = Directory('${installed.parent.path}/Saves')
          .listSync()
          .map((item) => p.basename(item.path));
      expect(names, unorderedEquals(['ordinary.previous', 'slot.sav']));
    },
  );

  test('installer never reinitializes a missing private account', () async {
    final managed = at(
      Directory('${root.path}/account/games'),
      trustedMount: root,
    );
    await expectLater(
      managed.install(manifest({'game.exe': 'abcdef'})),
      throwsFormatException,
    );
    expect(await root.list().isEmpty, isTrue);
    expect(hits, isEmpty);
  });

  test(
    'a lost volume cannot activate a download on a same-path replacement',
    () async {
      final profile = await root.createTemp('account-');
      var attached = true;
      final managed = at(
        Directory('${profile.path}/games'),
        trustedMount: root,
        verifyStorage: () async {
          if (!attached) throw StateError('Detached');
        },
      );
      final base = manifest({'game.exe': 'abcdef'});
      final original = await managed.install(base);
      files[0] = 'new';
      await expectLater(
        managed.install(
          manifest({'game.exe': 'new'}),
          onProgress: (received, total) {
            if (received == total) attached = false;
          },
        ),
        throwsStateError,
      );
      expect(attached, isFalse);
      await expectLater(managed.currentBuild(5), throwsStateError);
      attached = true;
      expect(await managed.currentBuild(5), GameInstaller.buildId(base));
      expect((await managed.executable(5))?.path, original.path);
      expect(await original.readAsString(), 'abcdef');
    },
  );

  test(
    'pending cache is rechecked after an asynchronous credential refresh',
    () async {
      final base = manifest({'game.exe': 'abcdef'});
      final pending = Directory(
        '${root.path}/5/pending-${GameInstaller.buildId(base)}',
      );
      final outside = await root.createTemp('unrelated-');
      final existing = await File('${outside.path}/0').writeAsString('keep');
      final redirected = at(
        root,
        authorization: () async {
          await pending.rename('${root.path}/unused');
          await Link(pending.path).create(outside.path);
          return 'Bearer credential';
        },
      );
      await expectLater(redirected.install(base), throwsFormatException);
      expect(await existing.readAsString(), 'keep');
      expect(await installer.currentBuild(5), isNull);
      expect(hits, isEmpty);
    },
  );

  test(
    'a cache redirect during save migration preserves the active build',
    () async {
      final first = await installer.install(manifest({'game.exe': 'abcdef'}));
      final outside = await root.createTemp('unrelated-');
      final sentinel = await File('${outside.path}/keep').writeAsString('safe');
      files[0] = 'new';
      final update = manifest({'game.exe': 'new'});
      final pending = Directory(
        '${root.path}/5/pending-${GameInstaller.buildId(update)}',
      );
      await expectLater(
        installer.install(
          update,
          extraSaveFiles: (_, _) async {
            await pending.rename('${root.path}/unused');
            await Link(pending.path).create(outside.path);
            return [];
          },
        ),
        throwsFormatException,
      );
      expect(await sentinel.readAsString(), 'safe');
      expect((await installer.executable(5))?.path, first.path);
      expect(await first.readAsString(), 'abcdef');
    },
  );

  test(
    'Windows short names accept direct installs but cannot hide a junction',
    () async {
      final real = await root.createTemp('long directory name ');
      // Convert only the working directory. No path enters the command string.
      final result = await Process.run('cmd.exe', [
        '/d',
        '/c',
        'for %I in (.) do @echo %~fsI',
      ], workingDirectory: real.path);
      expect(result.exitCode, 0);
      final alias = (result.stdout as String).trim();
      expect(await FileSystemEntity.identical(alias, real.path), isTrue);
      if (alias == await real.resolveSymbolicLinks()) {
        markTestSkipped('Short names disabled on the test volume');
        return;
      }
      final games = at(Directory('$alias/games'));
      final base = manifest({'game.exe': 'abcdef'});
      expect(await (await games.install(base)).readAsString(), 'abcdef');
      expect(await games.currentBuild(5), GameInstaller.buildId(base));
      final outside = await root.createTemp('outside-');
      await Link('${real.path}/redirect').create(outside.path);
      await expectLater(
        at(Directory('$alias/redirect/games')).install(base),
        throwsFormatException,
      );
      expect(await outside.list().isEmpty, isTrue);
    },
    skip: !Platform.isWindows,
  );

  test('retries throttled downloads with a bounded budget', () async {
    throttles = 1;
    final first = await installer.install(manifest({'game.exe': 'abcdef'}));
    expect(hits, ['0/', '0/']);
    throttles = 10;
    await expectLater(
      installer.install(manifest({'game.exe': 'changed'})),
      throwsA(isA<HttpException>()),
    );
    expect(hits.length, 5);
    expect((await installer.executable(5))?.path, first.path);
  });

  test(
    'repair preserves the previous version and rollback checks it offline',
    () async {
      final before = await installer.install(manifest({'game.exe': 'abcdef'}));
      files[0] = 'new';
      final next = manifest({'game.exe': 'new'});
      final after = await installer.install(next);
      expect((await installer.install(next)).path, after.path);
      expect(hits.length, 2);
      await after.writeAsString('bad');
      final repaired = await installer.install(next);
      expect(await repaired.readAsString(), 'new');
      expect(hits.length, 3);
      await before.writeAsString('broken');
      await expectLater(installer.rollback(5), throwsFormatException);
      expect((await installer.executable(5))?.path, repaired.path);
      await before.writeAsString('abcdef');
      expect((await installer.rollback(5)).path, before.path);
      expect(hits.length, 3);
    },
  );

  test('resumes by byte offset, updates changed files only, carries saves and rolls back offline', () async {
    final base = manifest({
      'game.exe': 'abcdef',
      'Data/script': 'text',
      'empty': '',
    });
    final id = GameInstaller.buildId(base);
    final partial = File('${root.path}/5/pending-$id/0');
    await partial.parent.create(recursive: true);
    await partial.writeAsString('ab');
    expect(await installer.currentBuild(5), isNull);
    final original = await installer.install(base);
    expect(await original.readAsString(), 'abcdef');
    expect(await installer.currentBuild(5), id);
    expect(hits, ['0/bytes=2-', '1/']);
    final saves = File('${original.parent.path}/Saves/slot1');
    await saves.parent.create();
    await saves.writeAsString('before');
    files[1] = 'updated';
    final patch = manifest({'game.exe': 'abcdef', 'Data/script': 'updated'});
    final next = await installer.install(patch);
    expect(hits, ['0/bytes=2-', '1/', '1/']);
    final migrated = File('${next.parent.path}/Saves/slot1');
    expect(await migrated.readAsString(), 'before');
    await migrated.writeAsString('after');
    final offline = GameInstaller(
      root: root,
      webBase: installer.webBase,
      authorization: () async => throw StateError('offline'),
    );
    expect((await offline.executable(5))?.path, next.path);
    expect((await offline.rollback(5)).path, original.path);
    expect(await saves.readAsString(), 'after');
    expect(await offline.currentBuild(5), id);
  });

  test(
    'binds the manifest to the selected game and patch before transfer',
    () async {
      final raw = manifest({'game.exe': 'abcdef'});
      await expectLater(
        installer.install(raw, expectedId: 7),
        throwsFormatException,
      );
      await expectLater(
        installer.install(raw, expectedPatch: 'en'),
        throwsFormatException,
      );
      expect(hits, isEmpty);
      expect(await root.list().isEmpty, isTrue);
      final result = await installer.install(
        raw,
        expectedId: 5,
        expectedPatch: '',
      );
      expect(await result.readAsString(), 'abcdef');
    },
  );

  test('corrupt partial data retries once without Range', () async {
    final base = manifest({'game.exe': 'abcdef'});
    final partial = File(
      '${root.path}/5/pending-${GameInstaller.buildId(base)}/0',
    );
    await partial.parent.create(recursive: true);
    await partial.writeAsString('xx');
    expect(await (await installer.install(base)).readAsString(), 'abcdef');
    expect(hits, ['0/bytes=2-', '0/']);
  });

  test('approved local saves survive an update and offline rollback without copying packaged assets', () async {
    final before = await installer.install(
      manifest({'game.exe': 'abcdef', 'data/script': 'text'}),
    );
    const name = 'data/slot.bin';
    final file = File('${before.parent.path}/$name');
    await file.writeAsString('progress');
    Future<List<String>> select(Directory release, String executable) async {
      expect(executable, 'game.exe');
      expect(await File('${release.path}/$name').exists(), isTrue);
      return [
        Platform.isWindows ? name.toUpperCase() : name,
        'data/script',
        'game.exe',
      ];
    }

    files[1] = 'patched';
    final updated = await installer.install(
      manifest({'game.exe': 'abcdef', 'data/script': 'patched'}),
      extraSaveFiles: select,
    );
    final copy = File('${updated.parent.path}/$name');
    expect(await copy.readAsString(), 'progress');
    expect(
      await File('${updated.parent.path}/data/script').readAsString(),
      'patched',
    );
    await copy.writeAsString('next');
    await installer.rollback(5, extraSaveFiles: select);
    expect(await file.readAsString(), 'next');
    expect(
      await File('${before.parent.path}/data/script').readAsString(),
      'text',
    );
  });

  test(
    'refuses save selections outside the release or overlapping new assets',
    () async {
      final original = await installer.install(
        manifest({'game.exe': 'abcdef'}),
      );
      final save = await File('${original.parent.path}/slot.bin')
          .writeAsString('local');
      for (final path in [
        '../outside',
        'slot.bin',
        '.vnvault-manifest.json',
        'missing.bin',
      ]) {
        await expectLater(
          installer.install(
            manifest({'game.exe': 'abcdef', 'slot.bin': 'text'}),
            extraSaveFiles: (_, _) async => [path],
          ),
          throwsFormatException,
          reason: path,
        );
        expect((await installer.executable(5))?.path, original.path);
        expect(await save.readAsString(), 'local');
      }
    },
  );

  test(
    'cancelling before the server sends headers releases the install lock',
    () async {
      stall = Completer<void>();
      stallBeforeHeaders = true;
      final base = manifest({'game.exe': 'abcdef'});
      final transfer = installer.install(
        base,
        cancelled: () => hits.isNotEmpty,
      );
      await expectLater(
        transfer.timeout(const Duration(seconds: 8)),
        throwsA(isA<InstallCancelled>()),
      );
      stall!.complete();
      stall = null;
      expect(await installer.currentBuild(5), isNull);
      expect(await (await installer.install(base)).readAsString(), 'abcdef');
    },
  );

  test('cancelling a stalled transfer keeps the active game and resumes the partial file', () async {
    files[0] = 'stable';
    final before = await installer.install(manifest({'game.exe': 'stable'}));
    final update = manifest({'game.exe': 'newest'});
    files[0] = 'newest';
    stall = Completer<void>();
    var stop = false;
    final transfer = installer.install(
      update,
      onProgress: (n, _) => stop = n == 2,
      cancelled: () => stop,
    );
    await expectLater(
      transfer.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          throw TimeoutException('Cancel after progress ($stop) failed');
        },
      ),
      throwsA(isA<InstallCancelled>()),
    );
    expect((await installer.executable(5))?.path, before.path);
    expect(await before.readAsString(), 'stable');
    stall!.complete();
    stall = null;
    expect(await (await installer.install(update)).readAsString(), 'newest');
    expect(hits, ['0/', '0/', '0/bytes=2-']);
  });

  test(
    'repair replaces a missing receipt before a later offline rollback',
    () async {
      final base = manifest({'game.exe': 'abcdef'});
      final game = await installer.install(base);
      await File('${game.parent.path}/.vnvault-manifest.json').delete();
      await installer.install(base);
      files[0] = 'new';
      await installer.install(manifest({'game.exe': 'new'}));
      expect(await (await installer.rollback(5)).readAsString(), 'abcdef');
      expect(hits, ['0/', '0/']);
    },
  );

  test('save migration refuses executable content', () async {
    final original = await installer.install(manifest({'game.exe': 'abcdef'}));
    final executable = File('${original.parent.path}/Save/plugin.DLL');
    await executable.parent.create();
    await executable.writeAsString('fixture');
    files[0] = 'new';
    await expectLater(
      installer.install(manifest({'game.exe': 'new'})),
      throwsFormatException,
    );
    expect((await installer.executable(5))?.path, original.path);
    expect(await executable.readAsString(), 'fixture');
  });

  test('a file may be replaced by a directory in an updated game', () async {
    await installer.install(manifest({'game.exe': 'abcdef', 'data': 'text'}));
    final next = await installer.install(
      manifest({'game.exe': 'abcdef', 'data/script': 'text'}),
    );
    expect(
      await File('${next.parent.path}/data/script').readAsString(),
      'text',
    );
    expect(hits, ['0/', '1/', '1/']);
    final reverted = await installer.rollback(5);
    expect(await File('${reverted.parent.path}/data').readAsString(), 'text');
  });

  test('update and rollback carry nested save folders and loose saves without reviving deleted slots', () async {
    final before = await installer.install(manifest({'game.exe': 'abcdef'}));
    const paths = ['Data/SaveData/slot1.bin', 'slot2.SAV', 'Save/slot3'];
    for (final name in paths) {
      final file = File('${before.parent.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsString('before');
    }
    files[0] = 'new';
    final next = await installer.install(manifest({'game.exe': 'new'}));
    for (final name in paths) {
      final file = File('${next.parent.path}/$name');
      expect(await file.readAsString(), 'before');
      await file.writeAsString('after');
    }
    await File('${next.parent.path}/Save/slot3').delete();
    final rollback = await installer.rollback(5);
    expect(await File('${rollback.parent.path}/Save/slot3').exists(), isFalse);
    final archive = await rollback.parent.parent
        .list()
        .where((entry) => entry.path.contains('prior-saves-'))
        .single;
    expect(await File('${archive.path}/Save/slot3').readAsString(), 'before');
    for (final name in paths.take(2)) {
      expect(
        await File('${rollback.parent.path}/$name').readAsString(),
        'after',
      );
    }
  });

  test('save symlinks never get copied into an update', () async {
    final before = await installer.install(manifest({'game.exe': 'abcdef'}));
    final external = await File('${root.path}/external')
        .writeAsString('outside');
    await Link('${before.parent.path}/slot.sav').create(external.path);
    files[0] = 'new';
    await expectLater(
      installer.install(manifest({'game.exe': 'new'})),
      throwsFormatException,
    );
    expect((await installer.executable(5))?.path, before.path);
    expect(await external.readAsString(), 'outside');
  }, skip: Platform.isWindows);

  test('failed verification, redirects and cancellation preserve the active install', () async {
    final first = await installer.install(manifest({'game.exe': 'abcdef'}));
    final other = manifest({'game.exe': 'broken'});
    await expectLater(installer.install(other), throwsFormatException);
    await expectLater(
      installer.install(other, cancelled: () => true),
      throwsA(isA<InstallCancelled>()),
    );
    redirect = true;
    await expectLater(installer.install(other), throwsA(isA<HttpException>()));
    expect(hits, ['0/', '0/', '0/']);
    expect((await installer.executable(5))?.path, first.path);
    expect(await first.readAsString(), 'abcdef');
  });

  test('rejects unsafe or ambiguous paths and modified manifest data before transfer', () async {
    for (final name in [
      '../outside',
      '..\\outside',
      '.hidden',
      '/root',
      'foo:ads',
      'C:/foo',
      'COM1.txt',
      'dir//file',
      'Saves/slot',
      'Data/SaveData/slot1',
      'file.SAV',
      'GAME.EXE',
      'game.exe/child',
    ]) {
      final raw = manifest({'game.exe': 'abcdef', name: 'text'});
      await expectLater(
        installer.install(raw),
        throwsFormatException,
        reason: name,
      );
    }
    final raw = manifest({'game.exe': 'abcdef'});
    await expectLater(
      installer.install(raw.replaceFirst('"id":5', '"id":6')),
      throwsFormatException,
    );
    expect(hits, isEmpty);
  });

  test(
    'StoragePaths resolves trustedMount lazily instead of in constructor',
    () async {
      final missing = Directory(p.join(root.path, 'does-not-exist-yet'));
      // Must not throw synchronously on construction.
      final paths = StoragePaths(missing);
      await expectLater(
        paths.check(p.join(missing.path, 'file')),
        throwsFormatException,
      );
      final real = await missing.create();
      final marker = await File(p.join(real.path, 'account', 'file'))
          .create(recursive: true);
      expect(await paths.check(marker.path), isTrue);
    },
  );

  test(
    'GameInstaller canonicalizes busy lock key across equivalent paths',
    () async {
      stall = Completer<void>();
      stallBeforeHeaders = true;
      final first = installer.install(manifest({'game.exe': 'abcdef'}));
      final alias = GameInstaller(
        root: Directory(p.join(root.path, '.')),
        webBase: installer.webBase,
        authorization: installer.authorization,
      );
      await expectLater(
        alias.install(manifest({'game.exe': 'abcdef'})),
        throwsStateError,
      );
      stall!.complete();
      stall = null;
      await first;
    },
  );

  test('selectedSaves rejects ancestor and descendant collisions with target files', () async {
    final original = await installer.install(manifest({'game.exe': 'abcdef'}));
    await File(p.join(original.parent.path, 'data'))
        .writeAsString('save-named-like-dir');
    await expectLater(
      installer.install(
        manifest({'game.exe': 'abcdef', 'data/script': 'text'}),
        extraSaveFiles: (_, _) async => ['data'],
      ),
      throwsFormatException,
    );
    await File(p.join(original.parent.path, 'data')).delete();
    await File(p.join(original.parent.path, 'data', 'script', 'sub'))
        .create(recursive: true);
    await File(p.join(original.parent.path, 'data', 'script', 'sub'))
        .writeAsString('nested-under-asset');
    await expectLater(
      installer.install(
        manifest({'game.exe': 'abcdef', 'data/script': 'text'}),
        extraSaveFiles: (_, _) async => ['data/script/sub'],
      ),
      throwsFormatException,
    );
  });

  test('activating a third build prunes unreferenced release and stale pending dirs but keeps prior-saves', () async {
    final v1 = await installer.install(manifest({'game.exe': 'abcdef'}));
    files[0] = 'second';
    final v2 = await installer.install(manifest({'game.exe': 'second'}));
    final game = v2.parent.parent;
    final stalePending = await Directory(p.join(game.path, 'pending-stale'))
        .create();
    final priorSaves = await Directory(p.join(game.path, 'prior-saves-keep'))
        .create();
    files[0] = 'third';
    final v3 = await installer.install(manifest({'game.exe': 'third'}));
    expect(await v1.parent.exists(), isFalse);
    expect(await stalePending.exists(), isFalse);
    expect(await v2.parent.exists(), isTrue);
    expect(await v3.parent.exists(), isTrue);
    expect(await priorSaves.exists(), isTrue);
  });
}
