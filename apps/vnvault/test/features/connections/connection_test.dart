import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/launcher/stream_controller.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';

import '../../support/test_folder.dart';

void main() {
  test(
    'Unmatched covers load and an ID plus cover still retries metadata',
    () async {
      final root = testFolder('vnvault-covers');
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      final requests = <int>[];
      var reviewRemoved = false;
      var match = 'v1';
      final delayed = Completer<void>();
      final release = Completer<void>();
      var holdNext = false;
      api.listen((request) async {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join()) as Fields;
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/rpc/library/profile') {
          request.response.write(jsonEncode('a' * 64));
        } else if (request.uri.path == '/api/rpc/library/list') {
          request.response.write(
            jsonEncode([
              for (final id in [1, 2])
                {
                  'id': id,
                  'folder': 'title-$id',
                  'title': 'title-$id',
                  if (id == 1) 'vndbId': match,
                  'executable': 'run.exe',
                },
            ]),
          );
        } else {
          expect(request.uri.path, '/api/rpc/library/details');
          final id = body['id'] as int;
          requests.add(id);
          final requestedMatch = match;
          if (holdNext) {
            holdNext = false;
            delayed.complete();
            await release.future;
          }
          request.response.write(
            jsonEncode(
              jsonEncode({
                if (id == 1) 'id': requestedMatch,
                if (id == 1 && requests.length > 1)
                  'original': requestedMatch == 'v1' ? '新星' : '星雲',
                if (!reviewRemoved)
                  'reviewedCover': {
                    'sexual': 0,
                    'violence': 0,
                    'bytes': 'AQID',
                  },
              }),
            ),
          );
        }
        await request.response.close();
      });
      final opened = await openLibrarySession(
        origin: Uri.parse('http://127.0.0.1:${api.port}'),
        root: root,
        key: 'fixture',
        runtime: GameRuntime(),
      );
      final session = opened.connection;
      final database = opened.database;
      addTearDown(session.close);
      final container = ProviderContainer(
        overrides: [
          connectionProvider.overrideWithValue(session),
          gameRuntimeProvider.overrideWithValue(opened.runtime),
          libraryDatabaseProvider.overrideWithValue(database),
          preferencesStoreProvider.overrideWithValue(database),
          saveMappingStoreProvider.overrideWithValue(database),
          workDatabaseProvider.overrideWithValue(opened.jobs),
        ],
      );
      addTearDown(container.dispose);
      final initial = Completer<void>();
      final retried = Completer<void>();
      final removed = Completer<void>();
      final rematched = Completer<void>();
      container.listen(libraryProvider, (_, value) {
        final novels = value.asData?.value.novels;
        if (novels == null || novels.length != 2) return;
        if (!initial.isCompleted &&
            novels.every((n) => n.reviewedCover(const Preferences()) != null)) {
          initial.complete();
        }
        if (!retried.isCompleted && novels.first.metadata['original'] == '新星') {
          retried.complete();
        }
        if (!rematched.isCompleted &&
            novels.first.metadata['original'] == '星雲') {
          rematched.complete();
        }
        if (reviewRemoved &&
            !removed.isCompleted &&
            novels.every((n) => !n.metadata.containsKey('reviewedCover'))) {
          removed.complete();
        }
      });
      const deadline = Duration(seconds: 10);
      await initial.future.timeout(deadline);
      expect(requests, [1, 2]);
      final controller = container.read(libraryProvider.notifier);
      await controller.refresh();
      await retried.future.timeout(deadline);
      expect(requests, [1, 2, 1]);
      reviewRemoved = true;
      await controller.refresh(metadataRefresh: true);
      await removed.future.timeout(deadline);
      expect(requests, [1, 2, 1, 1, 2]);
      final rows = await database.all();
      expect(Novel.decode(rows.first.metadata)['original'], '新星');
      expect(Novel.decode(rows.last.metadata), isEmpty);

      // A delayed detail response from before a rematch must not put the
      // previous title back in the UI or in the offline database.
      holdNext = true;
      final prior = (await container.read(libraryProvider.future)).novels.first;
      final pending = controller.details(prior);
      try {
        await delayed.future.timeout(deadline);
        match = 'v2';
        await controller.refresh();
        await rematched.future.timeout(deadline);
      } finally {
        release.complete();
      }
      await pending;
      final updated = (await container.read(libraryProvider.future))
          .novels
          .first;
      expect(updated.metadata, {'id': 'v2', 'original': '星雲'});
      expect(
        Novel.decode((await database.title(1))?.metadata),
        updated.metadata,
      );
    },
  );

  test('Matched metadata is searchable after an offline restart', () async {
    final root = testFolder('vnvault-details');
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    api.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join()) as Fields;
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/rpc/library/profile') {
        request.response.write(jsonEncode('a' * 64));
      } else if (request.uri.path == '/api/rpc/library/list') {
        expect(body['offset'], 0);
        request.response.write(
          jsonEncode([
            {
              'id': 3,
              'folder': 'Aurora',
              'title': 'Aurora',
              'vndbId': 'v3',
              'executable': 'run.exe',
            },
          ]),
        );
      } else {
        expect(request.uri.path, '/api/rpc/library/details');
        expect(body['id'], 3);
        request.response.write(
          jsonEncode(
            jsonEncode({
              'id': 'v3',
              'original': '星空',
              'releases': [
                {
                  'languages': ['ja'],
                  'producers': [
                    {'name': 'Snowbird'},
                  ],
                },
              ],
              'characters': [
                {
                  'name': 'Eve',
                  'spoiler': 0,
                  'voices': [
                    {'name': 'Voice Actor'},
                  ],
                  'traits': [
                    {'name': 'Angel', 'spoiler': 1},
                  ],
                },
              ],
            }),
          ),
        );
      }
      await request.response.close();
    });
    Future<LibrarySession> open(String key) => openLibrarySession(
      origin: Uri.parse('http://127.0.0.1:${api.port}'),
      root: root,
      key: key,
      runtime: GameRuntime(),
    );
    final session = await open('sample');
    final container = ProviderContainer(
      overrides: [
        connectionProvider.overrideWithValue(session.connection),
        gameRuntimeProvider.overrideWithValue(session.runtime),
        libraryDatabaseProvider.overrideWithValue(session.database),
        preferencesStoreProvider.overrideWithValue(session.database),
        saveMappingStoreProvider.overrideWithValue(session.database),
        workDatabaseProvider.overrideWithValue(session.jobs),
      ],
    );
    final hydrated = Completer<void>();
    container.listen(libraryProvider, (_, value) {
      final catalog = value.asData?.value;
      // A list page can contain the ID before the details RPC completes.
      if (catalog != null &&
          catalog.novels.any(
            (n) => n.metadata['id'] == 'v3' && n.metadata['original'] == '星空',
          ) &&
          !hydrated.isCompleted) {
        hydrated.complete();
      }
    });
    try {
      await hydrated.future.timeout(const Duration(seconds: 20));
    } finally {
      container.dispose();
      await session.connection.close();
    }
    final cached = await open('');
    addTearDown(cached.connection.close);
    final offline = ProviderContainer(
      overrides: [
        connectionProvider.overrideWithValue(cached.connection),
        gameRuntimeProvider.overrideWithValue(cached.runtime),
        libraryDatabaseProvider.overrideWithValue(cached.database),
        preferencesStoreProvider.overrideWithValue(cached.database),
        saveMappingStoreProvider.overrideWithValue(cached.database),
        workDatabaseProvider.overrideWithValue(cached.jobs),
      ],
    );
    addTearDown(offline.dispose);
    final catalog = await offline.read(libraryProvider.future);
    expect(catalog.stale, isTrue);
    final novel = catalog.novels.single;
    expect(
      novel.matches('v3 星空 Snowbird ja actor', const Preferences()),
      isTrue,
    );
    expect(novel.matches('Angel', const Preferences()), isFalse);
    expect(novel.matches('Angel', const Preferences(spoiler: 1)), isTrue);
  });
  test(
    'Mobile private session leaves no files and releases its own lease',
    () async {
      final root = testFolder('vnvault-session');
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      final calls = <String>[];
      api.listen((request) async {
        final response = request.response;
        response.headers.contentType = ContentType.json;
        expect(request.headers.value('Authorization'), 'Bearer sample-session');
        final body = await utf8.decoder.bind(request).join();
        if (request.uri.path == '/api/rpc/library/profile') {
          response.write(jsonEncode('a' * 64));
        } else {
          expect(request.uri.path, '/api/rpc/play/control');
          final payload = jsonDecode(body) as Map<String, dynamic>;
          calls.add(payload['action'] as String);
          response.write(jsonEncode('{"state":"waiting","lease":"abc"}'));
        }
        await response.close();
      });
      final opened = await openLibrarySession(
        origin: Uri.parse('http://127.0.0.1:${api.port}/'),
        root: root,
        key: 'sample-session',
        runtime: GameRuntime(private: true),
        private: true,
        inMemory: true,
      );
      final connection = opened.connection;
      await controlStream(
        connection,
        id: 1,
        host: '1',
        action: StreamAction.start,
        webRtc: true,
      );
      await controlStream(
        connection,
        id: 1,
        host: '1',
        action: StreamAction.resume,
        webRtc: true,
        generation: 'one',
      );
      await controlStream(
        connection,
        id: 1,
        host: '1',
        action: StreamAction.takeover,
        webRtc: true,
        generation: 'two',
      );
      await controlStream(
        connection,
        id: 1,
        host: '1',
        action: StreamAction.resume,
        webRtc: false,
        generation: 'three',
      );
      connection.rememberLease('abc', 1, '1');
      await connection.close();
      expect(calls, [
        'start:webrtc',
        'resume:webrtc:one',
        'takeover:webrtc:two',
        'resume:three',
        'detach:abc',
      ]);
      expect(await root.list().toList(), isEmpty);
    },
  );
}
