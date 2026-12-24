import 'dart:async';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  for (final rtc in [false, true]) {
    final description = rtc ? 'WebRTC signaling' : 'WebSocket playback';
    Future<Object> connect(Uri endpoint, SelkiesConnectionAttempt attempt) =>
        rtc
        ? SelkiesSignaling.connect(endpoint, attempt: attempt)
        : SelkiesSession.connect(
            endpoint,
            accept: (_) => true,
            attempt: attempt,
          );

    test(
      '$description skips a cancelled upgrade before network access',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((_) => fail('Unexpected connection after cancellation'));
        final endpoint = Uri.parse(
          'ws://127.0.0.1:${server.port}/api/websockets',
        );
        final attempt = SelkiesConnectionAttempt()..cancel();
        await expectLater(
          connect(endpoint, attempt),
          throwsA(isA<WebSocketException>()),
        );
      },
    );

    test('$description aborts a stalled handshake on lock', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final requestStarted = Completer<void>();
      final disconnected = Completer<void>();
      server.listen((socket) {
        addTearDown(socket.destroy);
        socket.listen(
          (_) {
            // Deliberately never reply to the upgrade request.
            if (!requestStarted.isCompleted) requestStarted.complete();
          },
          onError: (Object _) {},
          onDone: disconnected.complete,
        );
      });
      final endpoint = Uri.parse(
        'ws://127.0.0.1:${server.port}/api/websockets',
      );
      final attempt = SelkiesConnectionAttempt();
      final result = expectLater(
        connect(endpoint, attempt),
        throwsA(
          anyOf(
            isA<HttpException>(),
            isA<WebSocketException>(),
            isA<SocketException>(),
          ),
        ),
      );
      await requestStarted.future.timeout(const Duration(seconds: 5));
      attempt
        ..cancel()
        ..cancel();
      await Future.wait([result, disconnected.future])
          .timeout(const Duration(seconds: 3));
    });
  }
}
