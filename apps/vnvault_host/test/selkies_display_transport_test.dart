import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_host/src/selkies_display.dart';

void main() {
  late SelkiesDisplay display;
  late List<String> switches;
  var enabled = true;
  var acknowledge = true;
  var current = 'websockets';
  var polls = 0;
  var tokenRevoked = false;
  var hangSessions = false;
  late Completer<void> hungStarted;
  late Completer<void> hungRelease;
  Object viewerId = 'old';

  setUp(() async {
    enabled = true;
    acknowledge = true;
    current = 'websockets';
    polls = 0;
    tokenRevoked = false;
    hangSessions = false;
    hungStarted = Completer<void>();
    hungRelease = Completer<void>();
    viewerId = 'old';
    switches = [];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    display = SelkiesDisplay(server.port, 'test-only');
    addTearDown(() {
      if (!hungRelease.isCompleted) hungRelease.complete();
      return server.close(force: true);
    });
    addTearDown(display.close);
    server.listen((request) async {
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer test-only',
      );
      if (request.uri.path == '/api/tokens') {
        expect(request.method, 'POST');
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        expect(body, isEmpty);
        tokenRevoked = true;
        request.response.write('{}');
      } else if (request.uri.path == '/api/sessions') {
        expect(request.method, 'GET');
        if (hangSessions) {
          hangSessions = false;
          if (!hungStarted.isCompleted) hungStarted.complete();
          await hungRelease.future;
          return;
        }
        request.response.write(
          jsonEncode({
            'sessions': [
              if (++polls == 1) {'id': viewerId, 'role': 'controller'},
            ],
          }),
        );
      } else if (request.uri.path == '/api/status') {
        expect(request.method, 'GET');
        request.response.write(
          jsonEncode({
            'current_mode': current,
            'enable_dual_mode': enabled,
            'available_modes': ['websockets', 'webrtc'],
          }),
        );
      } else {
        expect(request.uri.path, '/api/switch');
        expect(request.method, 'POST');
        final body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        final mode = body['mode'] as String;
        switches.add(mode);
        if (acknowledge) current = mode;
        request.response.write(
          jsonEncode({'status': 'success', 'mode': current}),
        );
      }
      await request.response.close();
    });
  });

  test(
    'switches only on changes and verifies the host on each attach',
    () async {
      await display.selectTransport(webRtc: false);
      await display.selectTransport(webRtc: true);
      await display.selectTransport(webRtc: true);
      await display.selectTransport(webRtc: false);
      expect(switches, ['webrtc', 'websockets']);
    },
  );

  test(
    'validateTransport rejects unavailable modes without switching',
    () async {
      enabled = false;
      await display.validateTransport(webRtc: false);
      await expectLater(
        display.validateTransport(webRtc: true),
        throwsStateError,
      );
      expect(switches, isEmpty);
    },
  );

  test(
    'fixed transport accepts the active mode and refuses switching',
    () async {
      enabled = false;
      await display.selectTransport(webRtc: false);
      await expectLater(
        display.selectTransport(webRtc: true),
        throwsStateError,
      );
      expect(switches, isEmpty);
    },
  );

  test('refuses to attach if the host acknowledges a different mode', () async {
    acknowledge = false;
    await expectLater(display.selectTransport(webRtc: true), throwsStateError);
  });

  test('revoke waits for the previous viewer to leave the display', () async {
    await display.replaceToken(null);
    expect(tokenRevoked, isTrue);
    expect(polls, 2);
  });

  test('rejects controllers without a usable identity', () async {
    viewerId = '';
    await expectLater(display.controllers(), throwsStateError);
  });

  test('times out and aborts a hung control request', () async {
    hangSessions = true;
    await expectLater(
      display.controllers(),
      throwsA(isA<TimeoutException>()),
    );
    expect(hungStarted.isCompleted, isTrue);
    expect(await display.controllers(), ['old']);
    hungRelease.complete();
  });
}
