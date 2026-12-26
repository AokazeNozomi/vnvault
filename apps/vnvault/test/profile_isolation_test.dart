import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/connections/profile_location.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/work/work_repository.dart';

void main() {
  late Directory temp;
  late Uri origin;
  late List<String> calls;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vnvault-identity-');
    addTearDown(() => temp.delete(recursive: true));
    calls = [];
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    origin = Uri.http('127.0.0.1:${api.port}', '/');
    api.listen((request) async {
      await request.drain<void>();
      expect(request.uri.path, '/api/rpc/library/profile');
      final auth = request.headers.value('authorization')!;
      calls.add(auth);
      request.response.headers.contentType = ContentType.json;
      switch (auth) {
        case 'Bearer first':
        case 'Bearer rotated':
          request.response.write(jsonEncode('a' * 64));
        case 'Bearer other':
          request.response.write(jsonEncode('b' * 64));
        case 'Bearer malformed':
          request.response.write(jsonEncode('../wrong'));
        default:
          request.response.statusCode = HttpStatus.unauthorized;
      }
      await request.response.close();
    });
  });

  Future<LibrarySession> open(String token, {bool private = false}) =>
      openLibrarySession(
        origin: origin,
        root: temp,
        private: private,
        key: token,
        runtime: GameRuntime(private: private),
      );

  for (final private in [false, true]) {
    final mode = private ? 'Private' : 'Standard';
    test(
      '$mode separates saves, downloads and cached data by authenticated owner',
      () async {
        final first = await open('first', private: private);
        final saved = File(
          p.join(first.connection.home.path, 'games', '1', 'Saves', 'slot'),
        );
        await saved.parent.create(recursive: true);
        await saved.writeAsString('progress');
        await first.database.replaceTitles([
          const Title(entry: 1, name: 'First', folder: 'one'),
        ]);
        await first.database.save(const Preferences(sync: false));
        await first.jobs.enqueue(
          Download(
            entry: 1,
            title: 'First',
            patch: '',
            paused: true,
            saveRecovery: false,
          ),
        );
        await first.connection.close();

        final second = await open('other', private: private);
        expect(second.connection.home.path, isNot(first.connection.home.path));
        expect(await second.connection.installer.root.exists(), isFalse);
        expect(await second.database.all(), isEmpty);
        expect(await second.jobs.all(), isEmpty);
        expect(second.connection.preferences.sync, isTrue);
        await second.connection.close();

        await expectLater(open('revoked', private: private), throwsException);
        await expectLater(
          open('malformed', private: private),
          throwsStateError,
        );
        final offline = await open('', private: private);
        expect(offline.connection.home.path, second.connection.home.path);
        expect(await offline.database.all(), isEmpty);
        await offline.connection.close();

        final rotated = await open('rotated', private: private);
        expect(rotated.connection.home.path, first.connection.home.path);
        expect((await rotated.database.all()).single.name, 'First');
        expect((await rotated.jobs.all()).single.paused, isTrue);
        expect(rotated.connection.preferences.sync, isFalse);
        expect(await saved.readAsString(), 'progress');
        await rotated.connection.close();
        final last = await open('', private: private);
        expect(last.connection.home.path, first.connection.home.path);
        expect(await saved.readAsString(), 'progress');
        await last.connection.close();
        expect(calls, [
          'Bearer first',
          'Bearer other',
          'Bearer revoked',
          'Bearer malformed',
          'Bearer rotated',
        ]);
      },
    );
  }

  test('legacy profiles are offline only and never silently assigned to a new token', () async {
    final legacy = await open('');
    await legacy.database.replaceTitles([
      const Title(entry: 1, name: 'Offline', folder: 'old'),
    ]);
    await legacy.connection.close();
    final online = await open('first');
    expect(online.connection.home.path, isNot(legacy.connection.home.path));
    expect(await online.database.all(), isEmpty);
    await online.connection.close();
    expect(await legacy.connection.home.exists(), isTrue);
    final marker =
        (await temp.list().where((e) => e.path.endsWith('.owner')).single)
            as File;
    await marker.writeAsString('../other');
    await expectLater(open(''), throwsStateError);
    expect(calls, ['Bearer first']);
  });

  test('a volume lost during sign-in cannot receive a profile on the underlying disk', () async {
    await expectLater(
      LibraryConnection.open(
        origin: origin,
        root: temp,
        key: 'first',
        private: true,
        runtime: GameRuntime(private: true),
        verifyStorage: () async {
          expect(calls, ['Bearer first']);
          throw StateError('Mount gone');
        },
      ),
      throwsStateError,
    );
    expect(await temp.list().isEmpty, isTrue);
  });

  test('cancellation never publishes a new offline selection', () async {
    final location = ProfileLocation(temp, origin, 'Player', private: true);
    final first = await open('first', private: true);
    await first.connection.close();
    await expectLater(
      location.remember('b' * 64, () => throw StateError('Cancelled')),
      throwsStateError,
    );
    final offline = await open('', private: true);
    expect(offline.connection.home.path, first.connection.home.path);
    expect(await temp.list().any((e) => e.path.endsWith('.tmp')), isFalse);
    await offline.connection.close();
  });

  test(
    'a late lock cleans the staged selector without switching owners',
    () async {
      final current = await open('first', private: true);
      await current.connection.close();
      var cleaned = false;
      final location = ProfileLocation(
        temp,
        origin,
        'Player',
        private: true,
        verifyStorage: () async {
          for (final file in temp.listSync().whereType<File>()) {
            if (file.path.endsWith('.tmp') && file.lengthSync() > 0) {
              throw StateError('Locked');
            }
          }
        },
        verifyCleanup: () async => cleaned = true,
      );
      await expectLater(location.remember('b' * 64, () {}), throwsStateError);
      expect(cleaned, isTrue);
      expect(await temp.list().any((e) => e.path.endsWith('.tmp')), isFalse);
      final selected = await open('', private: true);
      expect(selected.connection.home.path, current.connection.home.path);
      await selected.connection.close();
    },
  );

  test(
    'a replacement volume cannot receive or lose an offline pointer',
    () async {
      final point = await temp.createTemp('profile-');
      final detached = Directory(p.join(temp.path, 'detached'));
      File? unrelated;
      final location = ProfileLocation(
        point,
        origin,
        'Player',
        private: true,
        verifyStorage: () async {
          if (unrelated != null) throw StateError('Wrong volume');
          final tmp = point
              .listSync()
              .where((e) => e.path.endsWith('.tmp'))
              .firstOrNull;
          if (tmp == null) return;
          await point.rename(detached.path);
          await point.create();
          unrelated = await File(tmp.path).writeAsString('keep');
          throw StateError('Volume changed');
        },
      );
      await expectLater(location.remember('a' * 64, () {}), throwsStateError);
      expect(await unrelated!.readAsString(), 'keep');
      expect(await point.list().any((e) => e.path.endsWith('.owner')), isFalse);
      expect(await File((await detached.list().single).path).length(), 0);
    },
  );

  test('a linked offline selector cannot redirect writes or reads', () async {
    final first = await open('first', private: true);
    await first.connection.close();
    final pointer = await temp
        .list()
        .where((e) => e.path.endsWith('.owner'))
        .single;
    final other = File(p.join(temp.path, 'bystander'));
    await other.writeAsString('b' * 64);
    await pointer.delete();
    await Link(pointer.path).create(other.path);
    await expectLater(open('', private: true), throwsStateError);
    await expectLater(open('rotated', private: true), throwsStateError);
    expect(await other.readAsString(), 'b' * 64);
  }, skip: !Platform.isLinux);
}
