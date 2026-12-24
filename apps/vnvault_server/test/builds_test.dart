import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/builds/catalog.dart';
import 'package:vnvault_server/src/builds/files.dart';
import 'package:vnvault_server/src/builds/reviewed_patch.dart';
import 'package:vnvault_server/src/generated/protocol.dart';

void main() {
  late Directory root;
  late BuildCatalog catalog;
  late BuildFiles route;
  final game = LibraryEntry(
    id: 2,
    folder: 'Series/One',
    title: 'One',
    executable: 'game.exe',
  );
  Future<File> write(String name, String data) async {
    final file = File('${root.path}/$name');
    await file.parent.create(recursive: true);
    return file.writeAsString(data);
  }

  Future<Response> get(String ref, {String? range, String? match}) =>
      route.serve(
        Uri.parse('https://host/api/v1/files/$ref'),
        Headers.fromMap({
          if (range != null) 'range': [range],
          if (match != null) 'if-match': [match],
        }),
      );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('builds-');
    catalog = BuildCatalog.forRoot(root);
    route = BuildFiles(root: root, authorize: (_, _) async => null);
    await write('Series/One/game.exe', '123456');
  });
  tearDown(() async {
    await catalog.dispose();
    await root.delete(recursive: true);
  });

  test(
    'the route serves only known ordinals, single ranges and matching hashes',
    () async {
      final revision = await catalog.prepare(game, '');
      final ref = '${revision.id}/0';
      final file = revision.files.single;
      final all = await get(ref, match: '"${file.hash}"');
      expect(all.statusCode, 200);
      expect(await all.readAsString(), '123456');
      final part = await get(ref, range: 'bytes=1-3');
      expect(part.statusCode, 206);
      expect(part.headers['content-range']!.single, 'bytes 1-3/6');
      expect(await part.readAsString(), '234');
      expect(await (await get(ref, range: 'bytes=3-')).readAsString(), '456');
      expect(await (await get(ref, range: 'bytes=-2')).readAsString(), '56');
      for (final range in [
        'bytes=6-',
        'bytes=4-1',
        'bytes=-0',
        'bytes=1-2,3-4',
        'junk',
      ]) {
        expect((await get(ref, range: range)).statusCode, 416);
      }
      expect((await get(ref, match: '"invalid"')).statusCode, 412);
      for (final id in [
        '${revision.id}/1',
        '${revision.id}/%2F',
        'invalid',
        '../../hidden',
        '$ref?name=foo',
      ]) {
        expect((await get(id)).statusCode, 403);
      }
      await write('Series/One/game.exe', 'new');
      expect((await get(ref)).statusCode, 403);
      expect((await catalog.prepare(game, '')).id, isNot(revision.id));
    },
  );
  test('patch overlays replace files without modifying originals or delivering saves', () async {
    await write('Series/One/Saves/play.bin', 'private');
    await write('Series/One/.cache/db', 'private');
    await write('Series/One/scene.sav', 'private');
    await write('Patches/Series/One/en/game.exe', 'english');
    await write('Patches/Series/One/en/Data/translation', 'script');
    await write('Patches/Series/Two/other/game.exe', 'unrelated');
    expect(await catalog.patches(game), ['en']);
    final before = await catalog.prepare(game, '');
    final after = await catalog.prepare(game, 'en');
    expect(before.files.length, 1);
    expect(after.files.map((f) => f.name), ['Data/translation', 'game.exe']);
    expect(await (await get('${after.id}/1')).readAsString(), 'english');
    expect(await (await get('${before.id}/0')).readAsString(), '123456');
    expect(after.id, isNot(before.id));
    for (final invalid in [
      '..',
      'en/../en',
      '../Two/other',
      'file:ads',
      'not-found',
    ]) {
      await expectLater(catalog.prepare(game, invalid), throwsStateError);
    }
  });

  test(
    'ZIP overlays are preflighted before materializing generated files',
    () async {
      Future<void> zip(String file, String target) async {
        final body = Archive()..addFile(ArchiveFile.string(target, 'English'));
        final source = await write('Patches/Series/One/$file.zip', '');
        await source.writeAsBytes(ZipEncoder().encode(body));
      }

      await zip('good', 'game.exe');
      final revision = await catalog.prepare(game, 'good.zip');
      expect(await (await get('${revision.id}/0')).readAsString(), 'English');
      await zip('bad', '../../other.exe');
      await expectLater(catalog.prepare(game, 'bad.zip'), throwsStateError);
      await zip('saves', 'savedata/player');
      await expectLater(catalog.prepare(game, 'saves.zip'), throwsStateError);
    },
  );
  test(
    'ordered patch sets enforce base compatibility and isolate ZIP layers',
    () async {
      final digest = sha256.convert('123456'.codeUnits).toString();
      const folder = 'Patches/Series/One';
      for (final name in ['a', 'b']) {
        final body = Archive()
          ..addFile(ArchiveFile.string('$name.txt', name))
          ..addFile(ArchiveFile.string('game.exe', name));
        final source = await write('$folder/$name.zip', '');
        await source.writeAsBytes(ZipEncoder().encode(body));
      }
      await write(
        '$folder/english.vvpatch',
        '{"requires":{"game.exe":"$digest"},"layers":["b.zip","a.zip"]}',
      );
      final revision = await catalog.prepare(game, 'english.vvpatch');
      expect(revision.files.map((f) => f.name), ['a.txt', 'b.txt', 'game.exe']);
      expect(await (await get('${revision.id}/1')).readAsString(), 'b');
      expect(await (await get('${revision.id}/2')).readAsString(), 'a');
      await write('Series/One/game.exe', 'other');
      await expectLater(
        catalog.prepare(game, 'english.vvpatch'),
        throwsStateError,
      );
      for (final layer in ['unknown', '../outside', 'english.vvpatch']) {
        await write('$folder/bad.vvpatch', '{"layers":["$layer"]}');
        await expectLater(
          catalog.prepare(game, 'bad.vvpatch'),
          throwsStateError,
        );
      }
    },
  );

  test(
    'refreshing an identical archive keeps a pending download readable',
    () async {
      final body = Archive()
        ..addFile(ArchiveFile.string('game.exe', 'updated'));
      final source = await write('Patches/Series/One/update.zip', '');
      await source.writeAsBytes(ZipEncoder().encode(body));
      final first = await catalog.prepare(game, 'update.zip');
      final download = await get('${first.id}/0');
      final second = await catalog.prepare(game, 'update.zip');
      expect(second.id, first.id);
      expect(await download.readAsString(), 'updated');
      await (await second.files.single.checked()).delete();
      final restored = await catalog.prepare(game, 'update.zip');
      expect(restored.id, first.id);
      expect(await (await get('${restored.id}/0')).readAsString(), 'updated');
    },
  );

  test(
    'identical bytes with a new timestamp refresh the direct source snapshot',
    () async {
      final first = await catalog.prepare(game, '');
      final file = File('${root.path}/Series/One/game.exe');
      await file.setLastModified(DateTime.utc(2001, 1, 1));
      expect((await get('${first.id}/0')).statusCode, 403);
      final second = await catalog.prepare(game, '');
      expect(second.id, first.id);
      expect(await (await get('${second.id}/0')).readAsString(), '123456');
    },
  );

  group('generated files with pending responses', () {
    late BuildRevision revision;
    late Directory workspace;
    late String ref;

    setUp(() async {
      final body = Archive()
        ..addFile(ArchiveFile.string('data.txt', 'English'));
      final archive = await write('Patches/Series/One/update.zip', '');
      await archive.writeAsBytes(ZipEncoder().encode(body));
      revision = await catalog.prepare(game, 'update.zip');
      workspace = Directory(revision.files.first.root);
      ref = '${revision.id}/0';
    });

    Future<void> refresh() async {
      final base = File('${root.path}/Series/One/game.exe');
      await base.setLastModified(DateTime.utc(2001));
      final next = await catalog.prepare(game, 'update.zip');
      expect(next.id, revision.id);
      expect(next.files.first.root, isNot(workspace.path));
    }

    test(
      'replacement preserves overlapping deferred range responses',
      () async {
        final first = await get(ref, range: 'bytes=1-3');
        final second = await get(ref, range: 'bytes=4-');
        await refresh();
        expect(await first.readAsString(), 'ngl');
        expect(await workspace.exists(), isTrue);
        expect(await second.readAsString(), 'ish');
        expect(await workspace.exists(), isFalse);
        expect(await (await get(ref)).readAsString(), 'English');
      },
    );

    test(
      'cache eviction stops new reads but lets a pending GET finish',
      () async {
        final pending = await get(ref);
        for (var id = 10; id < 74; id++) {
          await catalog.prepare(
            LibraryEntry(
              id: id,
              folder: game.folder,
              title: game.title,
              executable: game.executable,
            ),
            '',
          );
        }
        expect((await get(ref)).statusCode, 403);
        expect(await pending.readAsString(), 'English');
        expect(await workspace.exists(), isFalse);
      },
    );

    test('discarded and rejected responses release the workspace', () async {
      expect((await get(ref, range: 'bytes=12-')).statusCode, 416);
      expect((await get(ref, match: '"stale"')).statusCode, 412);
      // Relic consumes a HEAD body without reading it.
      (await get(ref)).body.consume();
      final aborted = await get(ref);
      await refresh();
      expect(await workspace.exists(), isTrue);
      await aborted.body.read().listen(null).cancel();
      expect(await workspace.exists(), isFalse);
    });

    test('a file read error releases the retired workspace', () async {
      final output = await revision.files.first.checked();
      final pending = await get(ref);
      await refresh();
      await output.delete();
      await expectLater(
        pending.readAsString(),
        throwsA(isA<FileSystemException>()),
      );
      expect(await workspace.exists(), isFalse);
    });
  });

  test(
    'a disconnect after streaming starts releases a disposed build',
    () async {
      const length = 512 * 1024;
      final body = Archive()
        ..addFile(ArchiveFile.string('game.exe', 'a' * length));
      final archive = await write('Patches/Series/One/large.zip', '');
      await archive.writeAsBytes(ZipEncoder().encode(body));
      final revision = await catalog.prepare(game, 'large.zip');
      final workspace = Directory(revision.files.single.root);
      final response = await get('${revision.id}/0');
      await for (final chunk in response.body.read()) {
        expect(chunk.length, inInclusiveRange(1, length - 1));
        await catalog.dispose();
        expect(await workspace.exists(), isTrue);
        break;
      }
      expect(await workspace.exists(), isFalse);
    },
  );

  test('installer payloads are only decoded as ZIPs, never executed', () async {
    final body = Archive()
      ..addFile(ArchiveFile.string('game.exe', 'installer'));
    final output = OutputMemoryStream()..writeBytes([0x4D, 0x5A, 0, 0]);
    ZipEncoder().encodeStream(body, output);
    final source = await write('Patches/Series/One/install.exe', '');
    await source.writeAsBytes(output.getBytes());
    final revision = await catalog.prepare(game, 'install.exe');
    expect(await (await get('${revision.id}/0')).readAsString(), 'installer');
    await source.writeAsString('MZ');
    await expectLater(catalog.prepare(game, 'install.exe'), throwsStateError);
  });

  test('a damaged ZIP cannot replace a previously published build', () async {
    final original = await catalog.prepare(game, '');
    final content = Archive()
      ..addFile(ArchiveFile.string('game.exe', 'modified'));
    final bytes = ZipEncoder().encode(content);
    final nameLength = bytes[26] + 256 * bytes[27];
    final extraLength = bytes[28] + 256 * bytes[29];
    bytes[30 + nameLength + extraLength] ^= 0x80;
    final source = await write('Patches/Series/One/damaged.zip', '');
    await source.writeAsBytes(bytes);
    await expectLater(catalog.prepare(game, 'damaged.zip'), throwsStateError);
    expect(await (await get('${original.id}/0')).readAsString(), '123456');
  });

  group('operator-reviewed patch export', () {
    late File setup;
    late File base;
    late Directory output;
    late String digest;
    setUp(() async {
      setup = await write('setup.exe', 'local fixture');
      base = File('${root.path}/Series/One/game.exe');
      output = Directory('${root.path}/english');
      digest = sha256.convert(await setup.readAsBytes()).toString();
    });
    Future<void> prepare(PatchRunner run) => prepareReviewedPatch(
      gameExecutable: base,
      installer: setup,
      installerSha256: digest,
      output: output,
      run: run,
    );

    test('stages only game content, exports changed files and pins the original executable', () async {
      await write('Series/One/Data/script', 'old');
      await write('Series/One/Save/private', 'save');
      late Directory scratch;
      await prepare((copy, prefix, target) async {
        scratch = prefix.parent;
        expect(copy.path, isNot(setup.path));
        expect(await copy.readAsString(), 'local fixture');
        expect(await Directory('${target.path}/Save').exists(), isFalse);
        expect(await File('${target.path}/game.exe').readAsString(), '123456');
        await File('${target.path}/Data/script').writeAsString('translated');
        await File('${target.path}/fonts').writeAsString('font');
        return 0;
      });
      expect(await scratch.exists(), isFalse);
      expect(
        await File('${root.path}/Series/One/Data/script').readAsString(),
        'old',
      );
      expect(
        await File('${output.path}/english-overlay/game.exe').exists(),
        isFalse,
      );
      await Directory('${root.path}/Patches/Series').create(recursive: true);
      await output.rename('${root.path}/Patches/Series/One');
      final revision = await catalog.prepare(game, 'english.vvpatch');
      expect(revision.files.map((f) => f.name), [
        'Data/script',
        'fonts',
        'game.exe',
      ]);
      expect(
        await (await get('${revision.id}/0')).readAsString(),
        'translated',
      );
      await base.writeAsString('different edition');
      await expectLater(
        catalog.prepare(game, 'english.vvpatch'),
        throwsStateError,
      );
    });

    test('checks the installer digest and refuses existing or nested output before execution', () async {
      Future<int> noLaunch(File _, Directory _, Directory _) =>
          fail('Installer must not start');
      await output.create();
      await expectLater(prepare(noLaunch), throwsFormatException);
      output = Directory('${base.parent.path}/work');
      await expectLater(prepare(noLaunch), throwsFormatException);
      output = Directory('${root.path}/unused');
      digest = '0' * 64;
      await expectLater(prepare(noLaunch), throwsFormatException);
      expect(await output.exists(), isFalse);
    });

    test(
      'a failed or unsupported installer leaves no publishable overlay',
      () async {
        await expectLater(prepare((_, _, _) async => 1), throwsStateError);
        await expectLater(prepare((_, _, _) async => 0), throwsFormatException);
        await expectLater(
          prepare((_, _, target) async {
            await File('${target.path}/game.exe').delete();
            return 0;
          }),
          throwsFormatException,
        );
        for (final name in ['personal.sav', 'reserved.xdelta']) {
          await expectLater(
            prepare((_, _, target) async {
              await File('${target.path}/$name').writeAsString('invalid');
              return 0;
            }),
            throwsFormatException,
          );
        }
        expect(await output.exists(), isFalse);
        expect(await base.readAsString(), '123456');
      },
    );

    test('rejects links in review output', () async {
      await expectLater(
        prepare((_, _, target) async {
          await Link('${target.path}/extra').create(setup.path);
          return 0;
        }),
        throwsFormatException,
      );
      expect(await output.exists(), isFalse);
    }, skip: Platform.isWindows);
  });

  if (Platform.isLinux && File('/usr/bin/xdelta3').existsSync()) {
    test(
      'xdelta layers target their predecessor without changing the base',
      () async {
        final base = await write(
          'Patches/Series/One/update/game.exe',
          'updated',
        );
        final next = await write('target.bin', 'translated');
        final delta = File(
          '${root.path}/Patches/Series/One/english/game.exe.xdelta',
        );
        await delta.parent.create(recursive: true);
        final encoded = await Process.run('xdelta3', [
          '-e',
          '-s',
          base.path,
          next.path,
          delta.path,
        ]);
        expect(encoded.exitCode, 0);
        await write(
          'Patches/Series/One/all.vvpatch',
          '{"layers":["update","english"]}',
        );
        final revision = await catalog.prepare(game, 'all.vvpatch');
        expect(
          await (await get('${revision.id}/0')).readAsString(),
          'translated',
        );
        expect(await base.readAsString(), 'updated');
      },
    );
  }

  test(
    'a symlink replacing a listed directory invalidates the download',
    () async {
      final revision = await catalog.prepare(game, '');
      await Directory('${root.path}/Series/One')
          .rename('${root.path}/Series/Two');
      await Link('${root.path}/Series/One').create('${root.path}/Series/Two');
      expect((await get('${revision.id}/0')).statusCode, 403);
      await expectLater(catalog.prepare(game, ''), throwsStateError);
    },
    skip: Platform.isWindows,
  );
}
