import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/saves.dart';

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
    temp = await Directory.systemTemp.createTemp('vnvault-save-test-');
    gameA = await Directory(p.join(temp.path, 'a')).create();
    gameB = await Directory(p.join(temp.path, 'b')).create();
    a = File(p.join(gameA.path, 'Saves', 'main.sav'));
    b = File(p.join(gameB.path, 'Saves', 'main.sav'));
    remote = _Remote();
    first = SaveSync.withRequest(remote.request, 1, gameA.path);
    second = SaveSync.withRequest(remote.request, 1, gameB.path);
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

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
          extraDirectories: ['../b'],
        ),
        throwsFormatException,
      );
    },
  );

  test('trusted Ludusavi directory rules work under a Wine prefix', () async {
    final prefix = p.join(temp.path, 'wine');
    const manifest = '''
Example:
  files:
    <winAppData>/Example:
      tags: [save]
      when:
        - os: windows
    <base>/config.json:
      tags: [config]
    <base>/../Outside:
      tags: [save]
    <base>/save/*.sav:
      tags: [save]
''';
    final roots = ludusaviSaveDirectories(
      manifest,
      'Example',
      gameA.path,
      prefix: prefix,
    );
    expect(roots, hasLength(1));
    expect(
      roots.values.single,
      endsWith(p.join('AppData', 'Roaming', 'Example')),
    );
    final save = File(p.join(roots.values.single, 'slot.dat'));
    await save.create(recursive: true);
    await save.writeAsString('wine');
    final source = SaveSync.withRequest(
      remote.request,
      1,
      gameA.path,
      locations: roots,
    );
    await source.beforeLaunch();
    final out = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      locations: {roots.keys.single: p.join(gameB.path, 'custom')},
    );
    await out.beforeLaunch();
    expect(
      await File(p.join(gameB.path, 'custom', 'slot.dat')).readAsString(),
      'wine',
    );
  });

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
      expect(rules.registryValueCount, 0);
      return SaveSync.withRequest(remote.request, 1, game.path, rules: rules);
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
            rules: ludusaviRules(
              combined,
              'Example',
              game.path,
              registryStore: registry,
              registryValues: const {
                registryKey: ['Progress', 'Score'],
              },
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
      rules: ludusaviRules(combined, 'Example', gameA.path),
    );
    final to = SaveSync.withRequest(
      remote.request,
      1,
      gameB.path,
      rules: ludusaviRules(
        combined,
        'Example',
        gameB.path,
        registryStore: fake,
        registryValues: const {
          registryKey: ['Progress'],
        },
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
}
