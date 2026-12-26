import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/src/websocket_stream.dart';
import 'package:selkies_dart/selkies_dart.dart';

final class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('gstreamer_flutter/player');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('close during pending decoder open closes player cleanly', () async {
    final calls = <String>[];
    final openGate = Completer<Map<String, Object>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'open') return openGate.future;
      if (call.method == 'close') return null;
      throw MissingPluginException();
    });

    final stream = WebSocketStream(
      frameRate: SelkiesFrameRate.fps30,
      software: false,
    );
    final opening = stream.open(
      Uri.parse('ws://127.0.0.1:1/api/websockets'),
      attempt: SelkiesConnectionAttempt(),
      auth: const SelkiesAnonymousAuth(),
      audio: false,
    );
    await pumpEventQueue();
    expect(calls, ['open']);
    final closing = stream.close();
    openGate.complete({'id': 1, 'texture': 1, 'decoder': 'vah264dec'});
    await opening;
    await closing;
    expect(calls, ['open', 'close']);
    expect(await stream.done, 'Disconnected');
  });

  test('failed session connect closes the opened decoder', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'open') {
        return {'id': 2, 'texture': 2, 'decoder': 'vah264dec'};
      }
      if (call.method == 'close') return null;
      throw MissingPluginException();
    });

    final stream = WebSocketStream(
      frameRate: SelkiesFrameRate.fps30,
      software: false,
    );
    await expectLater(
      stream.open(
        Uri.parse('https://invalid.example'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      ),
      throwsFormatException,
    );
    expect(calls, ['open', 'close']);
    expect(await stream.done, 'Disconnected');
  });

  test('close after connect tears down session and decoder', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final socketDone = Completer<void>();
      unawaited(
        server.first.then((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((_) {}, onDone: socketDone.complete);
        }),
      );

      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'open') {
          return {'id': 3, 'texture': 3, 'decoder': 'vah264dec'};
        }
        if (call.method == 'close') return null;
        throw MissingPluginException();
      });

      final stream = WebSocketStream(
        frameRate: SelkiesFrameRate.fps30,
        software: false,
      );
      await stream.open(
        Uri.parse('ws://127.0.0.1:${server.port}/api/websockets'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      expect(stream.isReady, isTrue);
      await stream.close();
      await socketDone.future;
      expect(calls, ['open', 'close']);
      expect(await stream.done, 'Disconnected');
    }, _LoopbackHttpOverrides());
  });
}
