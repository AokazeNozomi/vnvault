import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_host/selkies_display.dart';

void main() {
  late SelkiesDisplay display;
  late List<String> switches;
  var enabled = true;
  var acknowledge = true;
  var current = 'websockets';

  setUp(() async {
    enabled = true;
    acknowledge = true;
    current = 'websockets';
    switches = [];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    display = SelkiesDisplay(server.port, 'test-only');
    addTearDown(() => server.close(force: true));
    addTearDown(display.close);
    server.listen((request) async {
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer test-only',
      );
      if (request.uri.path == '/api/status') {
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
}
