import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/vnvault_client.dart';

class _Reader implements ClientAuthKeyProvider {
  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment['API_KEY']!}';
}

/// Only run in the isolated smoke environment with a disposable game 1.
void main() {
  test(
    'PostgreSQL arbitrates concurrent commits and restores both branches',
    () async {
      final temp = await Directory.systemTemp.createTemp('save-rpc-');
      addTearDown(() => temp.delete(recursive: true));
      final client = Client('http://127.0.0.1:8080/')
        ..authKeyProvider = _Reader();
      addTearDown(client.close);
      final gameA = await Directory(p.join(temp.path, 'a')).create();
      final gameB = await Directory(p.join(temp.path, 'b')).create();
      final first = SaveSync(client, 1, gameA.path);
      final second = SaveSync(client, 1, gameB.path);
      await first.beforeLaunch();
      await second.beforeLaunch();
      final a = File(p.join(gameA.path, 'Saves', 'main.sav'));
      final b = File(p.join(gameB.path, 'Saves', 'main.sav'));
      await a.create(recursive: true);
      await b.create(recursive: true);
      await a.writeAsString('A' * 17000);
      await b.writeAsString('B' * 17000);
      Future<bool> commit(SaveSync game) async {
        try {
          await game.afterExit();
          return true;
        } on SaveConflict catch (e) {
          expect(e.preserved?.conflict, isTrue);
          return false;
        }
      }

      final results = await Future.wait([commit(first), commit(second)]);
      expect(results, unorderedEquals([true, false]));
      final records = await first.history();
      final current = records.singleWhere((s) => s.current);
      final conflict = records.singleWhere((s) => s.conflict);
      expect(records, hasLength(2));
      final branch = await first.restore(conflict.id, reviewedHistory: records);
      expect(branch.parent, current.id);
      expect(await a.readAsString(), (results.first ? 'B' : 'A') * 17000);
      await expectLater(
        second.keepLocal(reviewedHistory: records),
        throwsA(isA<SaveConflict>()),
      );
      await expectLater(
        first.restore(current.id, reviewedHistory: records),
        throwsA(isA<SaveConflict>()),
      );
      expect(
        (await first.history()).singleWhere((s) => s.current).id,
        branch.id,
      );
      await first.restore(current.id, reviewedHistory: await first.history());
      expect(await a.readAsString(), (results.first ? 'A' : 'B') * 17000);

      final stale = await client.save.sync(
        1,
        jsonEncode({
          'op': 'write',
          'id': current.id,
          'part': 0,
          'payload': 'AA==',
        }),
      );
      expect(jsonDecode(stale), {'error': 'invalid'});
      final badSize = await client.save.sync(
        1,
        jsonEncode({
          'op': 'begin',
          'digest': '0' * 64,
          'bytes': -1,
          'files': 1,
        }),
      );
      expect(jsonDecode(badSize), {'error': 'invalid'});
      final unknownParent = await client.save.sync(
        1,
        jsonEncode({
          'op': 'begin',
          'parent': '0' * 64,
          'digest': current.digest,
          'bytes': current.bytes,
          'files': current.files,
        }),
      );
      expect(jsonDecode(unknownParent), {'error': 'invalid'});
      Future<Map<String, dynamic>> send(Map<String, Object> value) async =>
          jsonDecode(await client.save.sync(1, jsonEncode(value)))
              as Map<String, dynamic>;
      for (final complete in [false, true]) {
        final pending = await send({
          'op': 'begin',
          'digest': '0' * 64,
          'bytes': 1,
          'files': 1,
        });
        final part = {
          'op': 'write',
          'id': pending['id'] as String,
          'part': 0,
          'payload': 'AA==',
        };
        if (complete) expect((await send(part))['ok'], isTrue);
        expect(
          (await send({
            'op': 'commit',
            'id': pending['id'] as String,
          }))['error'],
          'invalid',
        );
        expect((await send(part))['error'], 'invalid');
      }
    },
    skip: Platform.environment['VNVAULT_TEST_SAVES'] != '1',
  );
}
