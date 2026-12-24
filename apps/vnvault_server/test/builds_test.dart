import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/builds/catalog.dart';
import 'package:vnvault_server/src/builds/files.dart';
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
