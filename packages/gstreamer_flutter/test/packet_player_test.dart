import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:gstreamer_flutter/selkies_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('gstreamer_flutter/player');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('registers a texture, checks status and releases only once', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'open' => {'id': 4, 'texture': 8, 'decoder': 'vah264dec'},
        'frames' => 10,
        'queued' => {'video': 1, 'audio': 2},
        'close' => null,
        _ => throw MissingPluginException(),
      };
    });
    final player = await PacketPlayer.open();
    expect(calls.first.arguments, {'audio': true, 'software': false});
    await tester.pumpWidget(PacketVideo(player: player));
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 8);
    expect(await player.decodedFrames, 10);
    expect(await player.queueDepth, (video: 1, audio: 2));
    expect(() => player.pushVideo(Uint8List(0)), throwsArgumentError);
    expect(
      () =>
          player.pushAudio(Uint8List(1), pts: const Duration(microseconds: -1)),
      throwsArgumentError,
    );
    await player.close();
    await player.close();
    expect(calls.last.arguments, 4);
    expect(calls.map((c) => c.method), ['open', 'frames', 'queued', 'close']);
    expect(() => player.pushVideo(Uint8List(1)), throwsStateError);
    await expectLater(player.decodedFrames, throwsStateError);
  });

  testWidgets('popping during decoder startup cancels before route disposal', (
    tester,
  ) async {
    final calls = <String>[];
    final disconnected = <String>[];
    final opened = Completer<Map<String, Object>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'open') return opened.future;
      if (call.method == 'close') return null;
      throw MissingPluginException();
    });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WidgetsApp(
        navigatorKey: navigator,
        color: const Color(0xff000000),
        onGenerateRoute: (settings) => PageRouteBuilder<void>(
          settings: settings,
          pageBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    final route = PageRouteBuilder<bool>(
      reverseTransitionDuration: const Duration(seconds: 1),
      pageBuilder: (_, _, _) => SelkiesPlayer(
        // A late connect would fail validation without opening a socket.
        endpoint: Uri.parse('https://invalid.example'),
        onDisconnected: disconnected.add,
      ),
    );
    final result = navigator.currentState!.push(route);
    await tester.pumpAndSettle();
    expect(calls, ['open']);
    navigator.currentState!.pop(false);
    expect(await result, isFalse);
    opened.complete({'id': 2, 'texture': 7, 'decoder': 'vah264dec'});
    await tester.pump();
    expect(route.isActive, isFalse);
    expect(find.byType(SelkiesPlayer, skipOffstage: false), findsOneWidget);
    expect(calls, ['open', 'close']);
    expect(disconnected, isEmpty);
    await tester.pumpAndSettle();
    expect(find.byType(SelkiesPlayer, skipOffstage: false), findsNothing);
    expect(calls, ['open', 'close']);
  });

  test('reports missing hardware without a silent fallback', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'gstreamer',
        message: 'No hardware decoder',
      );
    });
    await expectLater(PacketPlayer.open(), throwsA(isA<PlatformException>()));
  });

  test('serializes rapid close and reopen without hitting busy', () async {
    final calls = <String>[];
    final closeGate = Completer<void>();
    var active = false;
    var nextId = 1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'open') {
        if (active) throw PlatformException(code: 'busy');
        active = true;
        return {'id': nextId++, 'texture': 1, 'decoder': 'vah264dec'};
      }
      if (call.method == 'close') {
        await closeGate.future;
        active = false;
        return null;
      }
      throw MissingPluginException();
    });

    final first = await PacketPlayer.open();
    final closing = first.close();
    final reopening = PacketPlayer.open();
    await pumpEventQueue();
    expect(calls, ['open', 'close']);
    closeGate.complete();
    await closing;
    final second = await reopening;
    expect(calls, ['open', 'close', 'open']);
    await second.close();
  });

  test('reopen during pending open waits for the cancelled close', () async {
    final calls = <String>[];
    final firstOpen = Completer<Map<String, Object>>();
    var active = false;
    var nextId = 1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'open') {
        if (active) throw PlatformException(code: 'busy');
        active = true;
        if (nextId == 1) {
          nextId++;
          return firstOpen.future;
        }
        return {'id': nextId++, 'texture': 2, 'decoder': 'vah264dec'};
      }
      if (call.method == 'close') {
        active = false;
        return null;
      }
      throw MissingPluginException();
    });

    final pendingFirst = PacketPlayer.open().then((player) async {
      await player.close();
    });
    final pendingSecond = PacketPlayer.open();
    await pumpEventQueue();
    expect(calls, ['open']);
    firstOpen.complete({'id': 1, 'texture': 1, 'decoder': 'vah264dec'});
    await pendingFirst;
    final second = await pendingSecond;
    expect(calls, ['open', 'close', 'open']);
    await second.close();
  });

  test('a failed open does not poison subsequent opens', () async {
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') {
        attempts++;
        if (attempts == 1) throw PlatformException(code: 'gstreamer');
        return {'id': 9, 'texture': 3, 'decoder': 'vah264dec'};
      }
      if (call.method == 'close') return null;
      throw MissingPluginException();
    });

    await expectLater(PacketPlayer.open(), throwsA(isA<PlatformException>()));
    final player = await PacketPlayer.open();
    expect(player.textureId, 3);
    await player.close();
  });

  testWidgets('didUpdateWidget asserts on key-replacement invariant', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') return Completer<Map<String, Object>>().future;
      if (call.method == 'close') return null;
      throw MissingPluginException();
    });
    final endpoint = Uri.parse('https://invalid.example');
    await tester.pumpWidget(
      SelkiesPlayer(
        endpoint: endpoint,
        auth: SelkiesTokenAuth('same-token'),
        onDisconnected: (_) {},
      ),
    );
    // Rebuilding with a new SelkiesTokenAuth holding the same token passes.
    await tester.pumpWidget(
      SelkiesPlayer(
        endpoint: endpoint,
        auth: SelkiesTokenAuth('same-token'),
        onDisconnected: (_) {},
      ),
    );
    expect(tester.takeException(), isNull);
    // Changing credentials without a new Key fails the debug assertion.
    await tester.pumpWidget(
      SelkiesPlayer(
        endpoint: endpoint,
        auth: SelkiesTokenAuth('other-token'),
        onDisconnected: (_) {},
      ),
    );
    expect(tester.takeException(), isA<AssertionError>());
  });
}
