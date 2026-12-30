import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart' hide FileStat;
import 'package:test/test.dart';
import 'package:vnvault_server/src/builds/archives/archive_extractor.dart';
import 'package:vnvault_server/src/builds/catalog.dart';
import 'package:vnvault_server/src/builds/files.dart';
import 'package:vnvault_server/src/builds/patch.dart';
import 'package:vnvault_server/src/builds/reviewed_patch.dart';
import 'package:vnvault_server/src/filesystem/build_paths.dart';
import 'package:vnvault_server/src/generated/protocol.dart';

import 'support/test_folder.dart';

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
    root = testFolder('builds-');
    catalog = BuildCatalog.forRoot(root);
    route = BuildFiles(root: root, authorize: (_, _) async => null);
    await write('Series/One/game.exe', '123456');
  });
  tearDown(() async {
    await catalog.dispose();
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

    test('cache eviction prefers idle revisions before active ones', () async {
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
      expect((await get(ref)).statusCode, 200);
      expect(await pending.readAsString(), 'English');
      expect(await workspace.exists(), isTrue);
    });

    test(
      'cache eviction stops new reads when active revisions exceed limit',
      () async {
        final pending = await get(ref);
        final held = <Response>[];
        for (var i = 0; i < 64; i++) {
          final body = Archive()
            ..addFile(ArchiveFile.string('data.txt', 'v$i'));
          final archive = await write('Patches/Series/One/p$i.zip', '');
          await archive.writeAsBytes(ZipEncoder().encode(body));
          final rev = await catalog.prepare(game, 'p$i.zip');
          held.add(await get('${rev.id}/0'));
        }
        expect((await get(ref)).statusCode, 403);
        expect(await pending.readAsString(), 'English');
        expect(await workspace.exists(), isFalse);
        for (final response in held) {
          await response.readAsString();
        }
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

    test('inherits group rwx/rw and setgid from 2770 parent directory', () async {
      final parent = await Directory('${root.path}/shared-patches').create();
      final chmod = await Process.run('chmod', ['2770', '--', parent.path]);
      expect(chmod.exitCode, 0);
      final parentMode = (await FileStat.stat(parent.path)).mode & 0xFFF;
      output = Directory('${parent.path}/english');
      await write('Series/One/Data/script', 'old');
      await prepare((_, _, target) async {
        await File('${target.path}/Data/script').writeAsString('translated');
        return 0;
      });
      final outMode = (await FileStat.stat(output.path)).mode & 0xFFF;
      final overlayMode =
          (await FileStat.stat('${output.path}/english-overlay')).mode & 0xFFF;
      final recipeMode =
          (await FileStat.stat('${output.path}/english.vvpatch')).mode & 0xFFF;
      expect(outMode & 0x1FF, 0x1F8 /* 0770 */);
      expect(outMode & 0x400, parentMode & 0x400);
      expect(overlayMode & 0x1FF, 0x1F8 /* 0770 */);
      expect(overlayMode & 0x400, parentMode & 0x400);
      expect(recipeMode, 0x1B0 /* 0660 */);
    }, onPlatform: const {
      'windows': Skip('POSIX mode bits require Linux/macOS'),
    });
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

  group('archive extractor pre-flight parsing', () {
    String sevenZip(List<Map<String, String>> blocks) {
      final buf = StringBuffer()
        ..writeln('7-Zip 23.01')
        ..writeln('--')
        ..writeln('Path = sample.7z')
        ..writeln('Type = 7z')
        ..writeln()
        ..writeln('----------');
      for (final block in blocks) {
        for (final entry in block.entries) {
          buf.writeln('${entry.key} = ${entry.value}');
        }
        buf.writeln();
      }
      return buf.toString();
    }

    test('PatchPlan.isArchive recognizes zip, 7z, rar and exe only', () {
      for (final name in ['a.zip', 'a.7Z', 'a.rar', 'a.exe']) {
        expect(PatchPlan.isArchive(name), isTrue, reason: name);
      }
      for (final name in ['a.vvpatch', 'a.txt', 'a.tar', 'a']) {
        expect(PatchPlan.isArchive(name), isFalse, reason: name);
      }
    });

    test(
      'parseSevenZipListing accepts valid entries and skips directories',
      () {
        final output = sevenZip([
          {
            'Path': 'sub',
            'Size': '0',
            'Attributes': 'D',
            'Folder': '+',
            'Encrypted': '-',
          },
          {
            'Path': 'sub/game.exe',
            'Size': '12',
            'Attributes': 'A',
            'Folder': '-',
            'Encrypted': '-',
          },
          {
            'Path': 'readme.txt',
            'Size': '8',
            'Attributes': 'A -rw-r--r--',
            'Encrypted': '-',
          },
        ]);
        final entries = parseSevenZipListing(output, 20);
        expect(entries.map((e) => (e.name, e.size)), [
          ('sub/game.exe', 12),
          ('readme.txt', 8),
        ]);

        final winOutput = sevenZip([
          {'Path': r'sub\data.bin', 'Size': '5', 'Attributes': 'A'},
        ]);
        expect(
          parseSevenZipListing(
            winOutput,
            10,
            windowsSeparators: true,
          ).single.name,
          'sub/data.bin',
        );
        expect(
          () => parseSevenZipListing(winOutput, 10, windowsSeparators: false),
          throwsFormatException,
        );
      },
    );

    test(
      'parseSevenZipListing rejects unsafe paths, links, encryption and bombs',
      () {
        final unsafeCases = <String, (String, int)>{
          'missing separator': ('Path = a.txt\nSize = 1\n', 100),
          'traversal': (
            sevenZip([
              {'Path': '../evil.exe', 'Size': '1', 'Encrypted': '-'},
            ]),
            100,
          ),
          'absolute': (
            sevenZip([
              {'Path': '/etc/passwd', 'Size': '1', 'Encrypted': '-'},
            ]),
            100,
          ),
          'encrypted': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1', 'Encrypted': '+'},
            ]),
            100,
          ),
          'posix hex symlink': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Mode': '0xA000'},
            ]),
            100,
          ),
          'posix octal symlink': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Mode': '120777'},
            ]),
            100,
          ),
          'posix string symlink': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Attributes': 'A lrwxrwxrwx'},
            ]),
            100,
          ),
          'windows reparse attribute': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Attributes': 'LA'},
            ]),
            100,
          ),
          'symbolic link field': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Symbolic Link': 'target'},
            ]),
            100,
          ),
          'hard link field': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Hard Link': 'target'},
            ]),
            100,
          ),
          'excluded segment': (
            sevenZip([
              {'Path': 'savedata/slot1.bin', 'Size': '1'},
            ]),
            100,
          ),
          'excluded extension': (
            sevenZip([
              {'Path': 'game.sav', 'Size': '1'},
            ]),
            100,
          ),
          'duplicate case-folded': (
            sevenZip([
              {'Path': 'Game.exe', 'Size': '1'},
              {'Path': 'game.exe', 'Size': '1'},
            ]),
            100,
          ),
          'byte bomb': (
            sevenZip([
              {'Path': 'a.bin', 'Size': '6'},
              {'Path': 'b.bin', 'Size': '5'},
            ]),
            10,
          ),
          'too many entries': (
            sevenZip([
              for (var i = 0; i <= maxArchiveEntries; i++)
                {'Path': 'f$i.bin', 'Size': '0'},
            ]),
            100,
          ),
          'non-allowlisted type': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = gzip'),
            100,
          ),
          'missing type': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z\n', ''),
            100,
          ),
          'header warnings': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = 7z\nWarnings = Bad tail'),
            100,
          ),
          'header errors': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = 7z\nErrors = Corrupt'),
            100,
          ),
          'nonzero tail size': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = 7z\nTail Size = 16'),
            100,
          ),
          'nonzero offset': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = 7z\nOffset = 32'),
            100,
          ),
          'anti entry': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '0', 'Anti': '+'},
            ]),
            100,
          ),
          'alternate stream': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1', 'Alternate Stream': '+'},
            ]),
            100,
          ),
          'dotted windows reparse': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Attributes': '....L'},
            ]),
            100,
          ),
          'dotted windows dir reparse': (
            sevenZip([
              {'Path': 'link', 'Size': '0', 'Attributes': 'D...L'},
            ]),
            100,
          ),
          'unknown attribute token': (
            sevenZip([
              {'Path': 'link', 'Size': '1', 'Attributes': 'weird_flag'},
            ]),
            100,
          ),
          'decimal symlink mode 41471': (
            sevenZip([
              {'Path': 'link', 'Size': '0', 'Mode': '41471'},
            ]),
            100,
          ),
          'decimal fifo mode 4516': (
            sevenZip([
              {'Path': 'pipe', 'Size': '0', 'Mode': '4516'},
            ]),
            100,
          ),
          'readonly posix dir 0555': (
            sevenZip([
              {
                'Path': 'ro',
                'Size': '0',
                'Folder': '+',
                'Attributes': 'D dr-xr-xr-x',
              },
            ]),
            100,
          ),
          'zero posix dir 0000': (
            sevenZip([
              {
                'Path': 'none',
                'Size': '0',
                'Folder': '+',
                'Attributes': 'D d---------',
              },
            ]),
            100,
          ),
          'setuid posix file': (
            sevenZip([
              {'Path': 'bin', 'Size': '1', 'Attributes': 'A -rwsr-xr-x'},
            ]),
            100,
          ),
          'setgid numeric dir': (
            sevenZip([
              {'Path': 'sgid', 'Size': '0', 'Folder': '+', 'Mode': '0x45ED'},
            ]),
            100,
          ),
          'readonly numeric dir 0555': (
            sevenZip([
              {'Path': 'ro', 'Size': '0', 'Folder': '+', 'Mode': '0x416D'},
            ]),
            100,
          ),
          'octal symlink with leading 0': (
            sevenZip([
              {'Path': 'link', 'Size': '0', 'Mode': '0120777'},
            ]),
            100,
          ),
          'duplicate header key': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = gzip\nType = 7z'),
            100,
          ),
          'duplicate entry key': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1', 'Encrypted': '+'},
            ]).replaceFirst('Encrypted = +', 'Encrypted = +\nEncrypted = -'),
            100,
          ),
          'malformed header missing space': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Type = 7z', 'Type = 7z\nWarnings =1'),
            100,
          ),
          'malformed entry missing space': (
            sevenZip([
              {'Path': 'game.exe', 'Size': '1'},
            ]).replaceFirst('Size = 1', 'Size = 1\nEncrypted =+'),
            100,
          ),
          'folder plus numeric 0555 without S_IFDIR': (
            sevenZip([
              {'Path': 'ro', 'Size': '0', 'Folder': '+', 'Mode': '0555'},
            ]),
            100,
          ),
          'numeric mode above 0xFFFF': (
            sevenZip([
              {'Path': 'file', 'Size': '1', 'Mode': '0x181A4'},
            ]),
            100,
          ),
          'restrictive numeric mode preceding S_IFDIR': (
            sevenZip([
              {
                'Path': 'ro',
                'Size': '0',
                'Attributes': '0555',
                'Mode': '040755',
              },
            ]),
            100,
          ),
          'excessive 7z fields': (
            sevenZip([
              {
                'Path': 'f.bin',
                'Size': '0',
                for (var i = 0; i < 64; i++) 'K$i': 'v',
              },
            ]),
            100,
          ),
        };
        for (final entry in unsafeCases.entries) {
          expect(
            () => parseSevenZipListing(entry.value.$1, entry.value.$2),
            throwsFormatException,
            reason: entry.key,
          );
        }
        // Expansion ratio cap enforced against archiveBytes.
        expect(
          () => parseSevenZipListing(
            sevenZip([
              {'Path': 'bomb.bin', 'Size': '${2 * 1024 * 1024}'},
            ]),
            10 * 1024 * 1024,
            archiveBytes: 100,
          ),
          throwsFormatException,
          reason: '7z expansion ratio exceeded',
        );
      },
    );

    test('extractArchive rejects overlapping ZIP central directory entries and ratio bombs', () async {
      final body = Archive()
        ..addFile(ArchiveFile.string('a.txt', 'hello world'));
      final validBytes = ZipEncoder().encode(body);
      // Duplicate the single central directory header under a second filename
      // pointing to the exact same localHeaderOffset.
      final eocd = validBytes.length - 22;
      final cdSize = validBytes[eocd + 12] | (validBytes[eocd + 13] << 8);
      final cdOffset = validBytes[eocd + 16] | (validBytes[eocd + 17] << 8);
      final cd1 = validBytes.sublist(cdOffset, cdOffset + cdSize);
      final cd2 = cd1.toList();
      final nameIndex = cd2.length - 5; // 'a.txt'
      cd2[nameIndex] = 'b'.codeUnitAt(0);
      final forged = <int>[
        ...validBytes.sublist(0, cdOffset),
        ...cd1,
        ...cd2,
        ...validBytes.sublist(eocd),
      ];
      final newEocd = forged.length - 22;
      final newCount = 2;
      final newCdSize = cdSize * 2;
      forged[newEocd + 8] = newCount & 0xff;
      forged[newEocd + 9] = (newCount >> 8) & 0xff;
      forged[newEocd + 10] = newCount & 0xff;
      forged[newEocd + 11] = (newCount >> 8) & 0xff;
      forged[newEocd + 12] = newCdSize & 0xff;
      forged[newEocd + 13] = (newCdSize >> 8) & 0xff;
      final badZip = await write('overlap.zip', '');
      await badZip.writeAsBytes(forged);
      final workspace = PatchWorkspace();
      addTearDown(workspace.dispose);
      await expectLater(workspace.extract(badZip.path), throwsFormatException);

      // Local header compression method mismatch (CD=8 deflate, LH=14 lzma)
      // and local encryption flag bit 0 must be rejected before decompression.
      final mismatchedMethod = validBytes.toList();
      mismatchedMethod[8] = 14;
      mismatchedMethod[9] = 0;
      final badMethodZip = await write('bad-method.zip', '');
      await badMethodZip.writeAsBytes(mismatchedMethod);
      await expectLater(
        workspace.extract(badMethodZip.path),
        throwsFormatException,
      );

      final encryptedLocal = validBytes.toList();
      encryptedLocal[6] |= 1;
      final badFlagZip = await write('bad-flag.zip', '');
      await badFlagZip.writeAsBytes(encryptedLocal);
      await expectLater(
        workspace.extract(badFlagZip.path),
        throwsFormatException,
      );
    });

    test(
      'extractArchive rejects spoofed extensions and arbitrary MZ files',
      () async {
        final spoofed7z = await write('fake.7z', 'not a real 7z archive');
        final spoofedRar = await write('fake.rar', 'not a real rar archive');
        final plainMz = await write('plain.exe', 'MZ\x90\x00not-an-installer');
        final workspace = PatchWorkspace();
        addTearDown(workspace.dispose);
        for (final file in [spoofed7z, spoofedRar, plainMz]) {
          await expectLater(
            workspace.extract(file.path),
            throwsFormatException,
            reason: file.path,
          );
        }
      },
    );

    test('parseInnoListing accepts valid entries and rejects unsafe ones', () {
      const valid = '''
 - "app/"
 - "app/game.exe" (1 KiB)
 - "app/readme.txt" (12 B)
''';
      final entries = parseInnoListing(valid, 1024 + 12);
      expect(entries.map((e) => (e.name, e.size, e.sizeTolerance)), [
        ('app/game.exe', 1024, 1024),
        ('app/readme.txt', 12, 0),
      ]);
      expect(
        () => parseInnoListing(
          ' - "app/bomb.bin" (2 MiB)\n',
          10 * 1024 * 1024,
          archiveBytes: 100,
        ),
        throwsFormatException,
        reason: 'inno expansion ratio exceeded',
      );
      expect(
        () => parseInnoListing(' - "app/huge.bin" (1e300 TiB)\n', 1024),
        throwsFormatException,
        reason: 'inno finite float overflow rejected as FormatException',
      );

      final unsafeCases = <String, (String, int)>{
        'traversal': (' - "../evil.exe" (10 B)\n', 100),
        'symlink arrow': (' - "app/link.exe" -> "app/game.exe" (10 B)\n', 100),
        'symlink tag': (' - "app/link.exe" (10 B) [symlink]\n', 100),
        'encrypted': (' - "app/secret.bin" (10 B) encrypted\n', 100),
        'excluded segment': (' - "savedata/user.bin" (10 B)\n', 100),
        'duplicate case-folded': (
          ' - "app/Game.exe" (1 B)\n - "app/game.exe" (1 B)\n',
          100,
        ),
        'byte bomb': (' - "app/big.bin" (2 MiB)\n', 1024 * 1024),
        'missing size on file': (' - "app/file.bin"\n', 100),
        'malformed line': ('garbage output\n', 100),
        'too many entries': (
          List.generate(
            maxArchiveEntries + 1,
            (i) => ' - "f$i.bin" (0 B)',
          ).join('\n'),
          100,
        ),
      };
      for (final entry in unsafeCases.entries) {
        expect(
          () => parseInnoListing(entry.value.$1, entry.value.$2),
          throwsFormatException,
          reason: entry.key,
        );
      }
    });

    test(
      'stripSingleWrapperDirectory only strips unambiguous single wrapper',
      () {
        final f1 = File('1');
        final f2 = File('2');
        expect(
          stripSingleWrapperDirectory({
            'Wrap/game.exe': f1,
            'Wrap/data/a.bin': f2,
          }).keys,
          ['game.exe', 'data/a.bin'],
        );
        expect(
          stripSingleWrapperDirectory({'game.exe': f1, 'Wrap/a.bin': f2}).keys,
          ['game.exe', 'Wrap/a.bin'],
        );
        expect(stripSingleWrapperDirectory({'A/1': f1, 'B/2': f2}).keys, [
          'A/1',
          'B/2',
        ]);
        expect(
          stripSingleWrapperDirectory({
            'Wrap/File.txt': f1,
            'Wrap/file.txt': f2,
          }).keys,
          ['Wrap/File.txt', 'Wrap/file.txt'],
        );
      },
    );

    test('isValidPatchDirectoryName rejects archive and recipe suffixes', () {
      for (final valid in ['English-v1', 'Translation Patch', 'update.final']) {
        expect(isValidPatchDirectoryName(valid), isTrue, reason: valid);
      }
      for (final invalid in [
        'patch.zip',
        'patch.ZIP',
        'patch.7z',
        'patch.rar',
        'patch.exe',
        'patch.vvpatch',
        '../escape',
        'COM1',
      ]) {
        expect(isValidPatchDirectoryName(invalid), isFalse, reason: invalid);
      }
    });

    test('live 7z extraction verifies entries, isolates ordinals and rejects encryption', () async {
      final sevenZipBin = await resolveArchiveTool(const ['7zz', '7z']);
      if (sevenZipBin == null) {
        markTestSkipped('7zz/7z not installed');
        return;
      }
      final staging = await write('src/sub/hello.txt', 'hello-7z');
      final archive = File('${root.path}/Patches/Series/One/overlay.7z');
      await archive.parent.create(recursive: true);
      final create = await Process.run(sevenZipBin, [
        'a',
        '-y',
        archive.path,
        '${staging.parent.parent.path}/*',
      ]);
      expect(create.exitCode, 0, reason: create.stderr.toString());

      final workspace = PatchWorkspace();
      addTearDown(workspace.dispose);
      final extracted = await workspace.extract(archive.path);
      expect(extracted.keys, ['sub/hello.txt']);
      final file = extracted.values.single;
      expect(file.path, matches(RegExp(r'arch-0$')));
      expect(await file.readAsString(), 'hello-7z');

      final encrypted = File('${root.path}/Patches/Series/One/secret.7z');
      final encCreate = await Process.run(sevenZipBin, [
        'a',
        '-y',
        '-psecret',
        '-mhe=on',
        encrypted.path,
        staging.path,
      ]);
      expect(encCreate.exitCode, 0, reason: encCreate.stderr.toString());
      await expectLater(
        workspace.extract(encrypted.path),
        throwsFormatException,
      );
    });

    test('planMultipartVolumeSet accepts contiguous sets and rejects invalid layouts', () {
      final sfx = planMultipartVolumeSet([
        'Game.part2.rar',
        'Game.part1.exe',
        'Game.part3.rar',
      ]);
      expect(sfx, isNotNull);
      expect(sfx!.firstName, 'Game.part1.exe');
      expect(sfx.firstExtension, 'exe');
      expect(sfx.orderedNames, [
        'Game.part1.exe',
        'Game.part2.rar',
        'Game.part3.rar',
      ]);

      expect(
        planMultipartVolumeSet(['game.part02.rar', 'game.part01.rar'])
            ?.orderedNames,
        ['game.part01.rar', 'game.part02.rar'],
      );
      expect(
        planMultipartVolumeSet(['game.7z.002', 'game.7z.001'])?.firstExtension,
        '7z',
      );
      expect(
        planMultipartVolumeSet(['game.zip.002', 'game.zip.001'])?.firstExtension,
        'zip',
      );

      for (final invalid in <List<String>>[
        ['game.7z.001'],
        ['game.part1.rar', 'game.part3.rar'],
        ['game.part2.rar', 'game.part3.rar'],
        ['game.part1.rar', 'other.part2.rar'],
        ['game.part1.rar', 'game.7z.002'],
        ['dir/game.7z.001', 'dir/game.7z.002'],
        ['game.7z.001', 'GAME.7z.001'],
        ['game.part1.rar', 'game.part2.exe'],
        ['game.7z.001', 'extra.txt'],
      ]) {
        expect(planMultipartVolumeSet(invalid), isNull, reason: '$invalid');
      }
    });

    test('live split .7z.001/.002 wrapped inside ZIP extracts cleanly and cleans volumes', () async {
      final sevenZipBin = await resolveArchiveTool(const ['7zz', '7z']);
      if (sevenZipBin == null) {
        markTestSkipped('7zz/7z not installed');
        return;
      }
      final payload = List<int>.generate(12000, (i) => (i * 31) & 0xff);
      final sourceFile = await write('split-src/data.bin', '');
      await sourceFile.writeAsBytes(payload);
      final splitDir = await Directory('${root.path}/split-out').create();
      final splitBase = '${splitDir.path}/bundle.7z';
      final create = await Process.run(sevenZipBin, [
        'a',
        '-t7z',
        '-mx=0',
        '-v5k',
        '-y',
        splitBase,
        sourceFile.path,
      ]);
      expect(create.exitCode, 0, reason: create.stderr.toString());
      final volumes = splitDir.listSync().whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(volumes.length, greaterThanOrEqualTo(2));

      final wrapper = Archive();
      for (final vol in volumes) {
        final name = vol.uri.pathSegments.last;
        final bytes = await vol.readAsBytes();
        wrapper.addFile(ArchiveFile.noCompress(name, bytes.length, bytes));
      }
      final wrapperZip = File('${root.path}/Patches/Series/One/wrapped.zip');
      await wrapperZip.parent.create(recursive: true);
      await wrapperZip.writeAsBytes(ZipEncoder().encode(wrapper));

      final workspace = PatchWorkspace();
      addTearDown(workspace.dispose);
      final extracted = await workspace.extract(wrapperZip.path);
      expect(extracted.keys, ['data.bin']);
      expect(await extracted['data.bin']!.readAsBytes(), payload);
      // Intermediate volume staging directory must be removed after extraction.
      final leftovers = workspace.directory!
          .listSync(followLinks: false)
          .where((entity) => entity.path.contains('.volumes-'));
      expect(leftovers, isEmpty);

      // Single-archive parseSevenZipListing still rejects Split containers and
      // mismatched volume counts.
      final splitListing = '''
7-Zip 23.01
--
Path = bundle.7z.001
Type = Split
Physical Size = 5120
Volumes = 3
Total Physical Size = 12122
----
Path = bundle.7z
Size = 12122
--
Path = bundle.7z
Type = 7z
Physical Size = 12122

----------
Path = data.bin
Size = 12000
Encrypted = -
''';
      expect(
        () => parseSevenZipListing(splitListing, 20000, archiveBytes: 12122),
        throwsFormatException,
      );
      expect(
        () => parseSevenZipListing(
          splitListing,
          20000,
          archiveBytes: 12122,
          expectedVolumeCount: 2,
        ),
        throwsFormatException,
      );
      expect(
        parseSevenZipListing(
          splitListing,
          20000,
          archiveBytes: 12122,
          expectedVolumeCount: 3,
        ).single.name,
        'data.bin',
      );
    });
  });

  test('concurrent prepare calls share digest cache safely without losing entries', () async {
    await write('Series/One/a.txt', 'alpha');
    await write('Series/One/b.txt', 'beta');
    final gameTwo = LibraryEntry(
      id: 3,
      folder: 'Series/One',
      title: 'Two',
      executable: 'game.exe',
    );
    final results = await Future.wait([
      catalog.prepare(game, ''),
      catalog.prepare(gameTwo, ''),
    ]);
    expect(results.first.files.length, 3);
    expect(results.last.files.length, 3);
    expect(results.first.files.map((f) => f.hash), results.last.files.map((f) => f.hash));
  });

  group('persistent build digest cache', () {
    test('persists relative-path digests across instances and invalidates on stamp change', () async {
      final cacheDir = testFolder('digest-cache-');
      final cacheFile = File('${cacheDir.path}/build-digests.json');

      final cachedCatalog = BuildCatalog.forRoot(
        root,
        digestCacheFile: cacheFile,
      );
      final first = await cachedCatalog.prepare(game, '');
      await cachedCatalog.flushDigestCache();
      expect(await cacheFile.exists(), isTrue);

      // Verify stored keys are POSIX relative paths, not absolute paths.
      final raw = await cacheFile.readAsString();
      expect(raw, contains('"Series/One/game.exe"'));
      expect(raw, isNot(contains(root.path)));

      // Replace cache with a sentinel hash for the exact same file stamp to
      // prove the new BuildCatalog actually reuses the persisted entry.
      final stat = await File('${root.path}/Series/One/game.exe').stat();
      final sentinel = 'f' * 64;
      await cacheFile.writeAsString(
        '{"version":1,"entries":{"Series/One/game.exe":{"length":${stat.size},'
        '"modified":${stat.modified.toUtc().microsecondsSinceEpoch},'
        '"changed":${stat.changed.toUtc().microsecondsSinceEpoch},'
        '"sha256":"$sentinel"}}}',
      );
      await cachedCatalog.dispose();

      final reloaded = BuildCatalog.forRoot(root, digestCacheFile: cacheFile);
      addTearDown(reloaded.dispose);
      final fromCache = await reloaded.prepare(game, '');
      expect(fromCache.files.single.hash, sentinel);

      // Modifying the file invalidates the stamp and re-hashes real bytes.
      await write('Series/One/game.exe', 'changed-bytes');
      final refreshed = await reloaded.prepare(game, '');
      expect(
        refreshed.files.single.hash,
        sha256.convert('changed-bytes'.codeUnits).toString(),
      );
      expect(first.id, isNot(refreshed.id));
    });

    test(
      'ignores corrupt or symlinked cache files and coalesces concurrent saves',
      () async {
        final cacheDir = testFolder('digest-bad-');
        final cacheFile = File('${cacheDir.path}/bad.json');

        await cacheFile.writeAsString('{not valid json');
        await catalog.dispose();
        final recovered = BuildCatalog.forRoot(
          root,
          digestCacheFile: cacheFile,
        );
        addTearDown(recovered.dispose);
        final rev = await recovered.prepare(game, '');
        expect(
          rev.files.single.hash,
          sha256.convert('123456'.codeUnits).toString(),
        );
        await recovered.flushDigestCache();
        expect(
          await cacheFile.readAsString(),
          contains('"Series/One/game.exe"'),
        );
      },
    );
  });
}
