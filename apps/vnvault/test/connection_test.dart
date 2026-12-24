import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/core/profile.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';

void main() {
  test('Matched metadata is searchable after an offline restart', () async {
    final root = await Directory.systemTemp.createTemp('vnvault-details');
    addTearDown(() => root.delete(recursive: true));
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    api.listen((request) async {
      final body =
          jsonDecode(await utf8.decoder.bind(request).join()) as Fields;
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/rpc/library/list') {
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
    Future<LibraryConnection> open(String key) => LibraryConnection.open(
      origin: Uri.parse('http://127.0.0.1:${api.port}'),
      root: root,
      key: key,
      runtime: GameRuntime(),
    );
    final session = await open('sample');
    final container = ProviderContainer(
      overrides: [connectionProvider.overrideWithValue(session)],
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
      await session.close();
    }
    final cached = await open('');
    addTearDown(cached.close);
    final offline = ProviderContainer(
      overrides: [connectionProvider.overrideWithValue(cached)],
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
      final root = await Directory.systemTemp.createTemp('vnvault-session');
      addTearDown(() => root.delete(recursive: true));
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      final calls = <String>[];
      api.listen((request) async {
        final response = request.response;
        response.headers.contentType = ContentType.json;
        expect(request.headers.value('Authorization'), 'Bearer sample-session');
        final body = await utf8.decoder.bind(request).join();
        if (request.uri.path == '/api/rpc/library/list') {
          response.write('[]');
        } else {
          expect(request.uri.path, '/api/rpc/play/control');
          final payload = jsonDecode(body) as Map<String, dynamic>;
          calls.add(payload['action'] as String);
          response.write(jsonEncode('{"state":"waiting","lease":"abc"}'));
        }
        await response.close();
      });
      final connection = await LibraryConnection.open(
        origin: Uri.parse('http://127.0.0.1:${api.port}/'),
        root: root,
        key: 'sample-session',
        runtime: GameRuntime(private: true),
        private: true,
        inMemory: true,
      );
      final novel = Novel(1, 'Moss', 'moss', false, {});
      final launcher = Launcher(
        connection,
        novel,
        const Preferences(webRtc: true),
      );
      await launcher.control('1', 'start');
      await launcher.control('1', 'resume', generation: 'one');
      await launcher.control('1', 'takeover', generation: 'two');
      await Launcher(
        connection,
        novel,
        const Preferences(),
      ).control('1', 'resume', generation: 'three');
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
