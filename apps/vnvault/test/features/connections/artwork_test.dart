import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/features/connections/artwork_client.dart';

void main() {
  late HttpServer server;
  late Uri url;
  late ArtworkClient client;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = Uri.parse('http://127.0.0.1:${server.port}/private-marker');
    client = ArtworkClient();
  });
  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test(
    'closing the owner stops in-flight artwork and rejects further requests',
    () async {
      final responseStarted = Completer<void>();
      final disconnected = Completer<void>();
      var requests = 0;
      server.listen((request) async {
        requests++;
        final connection = await request.response.detachSocket(
          writeHeaders: false,
        );
        connection.listen(
          (_) {},
          onError: (Object _) {},
          onDone: () {
            if (!disconnected.isCompleted) disconnected.complete();
            connection.destroy();
          },
        );
        connection.write('HTTP/1.1 200 OK\r\nContent-Length: 4096\r\n\r\na');
        await connection.flush();
        responseStarted.complete();
      });
      final failed = throwsA(
        isA<StateError>().having(
          (error) => error.toString(),
          'sanitized error',
          isNot(contains(url.path)),
        ),
      );
      final load = expectLater(client.load(url), failed);
      await responseStarted.future.timeout(const Duration(seconds: 4));
      client.close();
      await load;
      await disconnected.future.timeout(const Duration(seconds: 4));
      await expectLater(client.load(url), failed);
      expect(requests, 1);
      expect(client.image(url).toString(), isNot(contains(url.path)));
    },
  );

  test(
    'images never follow redirects and cache keys stay inside one connection',
    () async {
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.path);
        if (request.uri.path == '/private-marker') {
          await request.response.redirect(url.resolve('/other'));
        } else {
          await request.response.close();
        }
      });
      await expectLater(client.load(url), throwsStateError);
      expect(requests, ['/private-marker']);
      expect(client.image(url), client.image(url));
      expect(
        client.image(url, cacheKey: 'snap-1'),
        client.image(url, cacheKey: 'snap-1'),
      );
      expect(
        client.image(url, cacheKey: 'snap-1'),
        isNot(client.image(url, cacheKey: 'snap-2')),
      );
      final second = ArtworkClient();
      addTearDown(second.close);
      expect(client.image(url), isNot(second.image(url)));
    },
  );

  test(
    'responses are size limited and successful images can be read',
    () async {
      server.listen((request) async {
        if (request.uri.path == '/large') {
          request.response.contentLength = ArtworkClient.maxBytes + 1;
          request.response.add([0]);
          await request.response.flush();
          return;
        }
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      for (var i = 0; i < 4; i++) {
        await expectLater(client.load(url.resolve('/large')), throwsStateError);
      }
      expect(await client.load(url).timeout(const Duration(seconds: 4)), [
        1,
        2,
        3,
      ]);
    },
  );
}
