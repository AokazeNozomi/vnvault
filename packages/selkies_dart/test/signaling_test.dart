import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  test(
    'signals only to the assigned peer, keeps credentials out of URL',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final endpoint = Uri.parse(
        'ws://127.0.0.1:${server.port}/p/api/websockets',
      );
      final incoming = server.first.then((request) {
        expect(request.uri.toString(), '/p/api/webrtc/signaling/');
        return WebSocketTransformer.upgrade(request);
      });
      final client = await SelkiesSignaling.connect(
        endpoint,
        auth: const SelkiesTokenAuth('controller'),
      );
      addTearDown(client.close);
      final socket = await incoming;
      addTearDown(socket.close);
      final sent = StreamIterator<dynamic>(socket);
      final messages = StreamIterator<Map<String, dynamic>>(client.messages);
      final next = messages.moveNext();
      expect(await sent.moveNext(), isTrue);
      final greeting = sent.current as String;
      expect(greeting, startsWith('HELLO client '));
      final hello =
          jsonDecode(greeting.substring('HELLO client '.length)) as Map;
      expect(hello['client_token'], 'controller');
      expect(hello['client_slot'], 1);
      socket.add('HELLO');
      expect(await sent.moveNext(), isTrue);
      expect(sent.current, 'SESSION server');
      socket.add('SESSION_OK server');
      socket.add('other {"sdp":"ignored"}');
      socket.add('server {"sdp":{"type":"offer"}}');
      expect(await next, isTrue);
      expect(messages.current, {
        'sdp': {'type': 'offer'},
      });
      client.send({
        'sdp': {'type': 'answer'},
      });
      expect(await sent.moveNext(), isTrue);
      expect(sent.current, 'server {"sdp":{"type":"answer"}}');
      await messages.cancel();
      await sent.cancel();
    },
  );

  test('rejects invalid credentials and unsafe endpoints', () async {
    for (final url in [
      'wss://example.invalid/api/websockets?token=secret',
      'wss://example.invalid/api/websockets#secret',
      'ws://localhost:8080/api/websockets',
      'wss://user@example.invalid/api/websockets',
    ]) {
      await expectLater(
        SelkiesSignaling.connect(Uri.parse(url)),
        throwsFormatException,
      );
    }
    for (final badAuth in const <SelkiesAuth>[
      SelkiesTokenAuth(''),
      SelkiesBasicAuth(username: 'user', password: ''),
      SelkiesBasicAuth(username: 'u:x', password: 'p'),
    ]) {
      await expectLater(
        SelkiesSignaling.connect(
          Uri.parse('wss://example.invalid/api/websockets'),
          auth: badAuth,
        ),
        throwsFormatException,
      );
    }
  });

  test('revocation releases held keyboard, pointer and pad exactly once', () {
    final sent = <String>[];
    final controls = SelkiesControls(sent.add)
      ..grant(true)
      ..key(65, down: true)
      ..pointer(70, 120, 5)
      ..gamepad(4, 1);
    sent.clear();
    controls
      ..grant(false)
      ..grant(false)
      ..heartbeat()
      ..pointer(5, 5, 1)
      ..gamepad(4, 1)
      ..key(65, down: true);
    expect(sent, ['m,70,120,0,0', 'kr', 'js,d,0']);
    sent.clear();
    controls
      ..grant(true)
      ..heartbeat()
      ..releaseInput();
    expect(sent, isEmpty);
  });

  test(
    'one controller per connection, bounded axes, focus and access release',
    () {
      final sent = <String>[];
      final controls = SelkiesControls(sent.add);
      controls.gamepad(1, 1);
      controls.grant(true);
      controls.gamepad(17, 1);
      controls.gamepad(0, double.nan);
      controls.gamepad(4, 1, axis: true);
      expect(sent, isEmpty);
      controls.gamepad(0, 1);
      controls.gamepad(3, -2, axis: true);
      controls.key(32, down: true);
      controls.pointer(1280, -5, 1);
      controls.heartbeat();
      controls.releaseInput();
      expect(sent, [
        'js,c,0,U3RhbmRhcmQgR2FtZXBhZA==,4,17',
        'js,b,0,0,1.0',
        'js,a,0,3,-1.0',
        'kd,32',
        'm,1279,0,1,0',
        'kh,32',
        'js,h,0',
        'm,1279,0,0,0',
        'kr',
        'js,d,0',
      ]);
      controls.gamepad(1, 1);
      controls.grant(false);
      sent.clear();
      controls.heartbeat();
      controls.releaseInput();
      controls.key(32, down: true);
      controls.pointer(1, 1, 1);
      expect(sent, isEmpty);
    },
  );
}
