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

  test('concurrent close calls share the same teardown', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(
        server.first.then((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((_) {});
        }),
      );

      final closeEntered = Completer<void>();
      final closeGate = Completer<void>();
      var closeCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          return {'id': 4, 'texture': 4, 'decoder': 'vah264dec'};
        }
        if (call.method == 'close') {
          closeCalls++;
          closeEntered.complete();
          await closeGate.future;
          return null;
        }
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

      var firstDone = false;
      var secondDone = false;
      final c1 = stream.close().then((_) => firstDone = true);
      final c2 = stream.close().then((_) => secondDone = true);
      await closeEntered.future;
      expect(firstDone, isFalse);
      expect(secondDone, isFalse);
      expect(closeCalls, 1);

      closeGate.complete();
      await Future.wait([c1, c2]);
      expect(firstDone, isTrue);
      expect(secondDone, isTrue);
      expect(closeCalls, 1);
    }, _LoopbackHttpOverrides());
  });

  test('poll completes done instead of throwing on decoder errors', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(
        server.first.then((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((_) {});
        }),
      );

      var failFrames = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          return {'id': 5, 'texture': 5, 'decoder': 'vah264dec'};
        }
        if (call.method == 'frames') {
          if (failFrames) throw PlatformException(code: 'boom');
          return 0;
        }
        if (call.method == 'queued') {
          throw PlatformException(code: 'queued-boom');
        }
        if (call.method == 'close') return null;
        throw MissingPluginException();
      });

      final stream1 = WebSocketStream(
        frameRate: SelkiesFrameRate.fps30,
        software: false,
      );
      await stream1.open(
        Uri.parse('ws://127.0.0.1:${server.port}/api/websockets'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      addTearDown(stream1.close);

      final result1 = await stream1.poll(
        elapsedMs: 100,
        includeDiagnostics: true,
        formatRate: (_) => '',
      );
      expect(result1, (status: null, sample: null));
      expect(await stream1.done, 'The decoder stopped.');

      failFrames = false;
      final server2 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server2.close(force: true));
      unawaited(
        server2.first.then((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((_) {});
        }),
      );
      final stream2 = WebSocketStream(
        frameRate: SelkiesFrameRate.fps30,
        software: false,
      );
      await stream2.open(
        Uri.parse('ws://127.0.0.1:${server2.port}/api/websockets'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      addTearDown(stream2.close);

      final result2 = await stream2.poll(
        elapsedMs: 100,
        includeDiagnostics: true,
        formatRate: (_) => '',
      );
      expect(result2, (status: null, sample: null));
      expect(await stream2.done, 'The decoder stopped.');
    }, _LoopbackHttpOverrides());
  });
}
