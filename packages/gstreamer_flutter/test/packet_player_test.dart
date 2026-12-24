import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';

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

  test('reports missing hardware without a silent fallback', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'gstreamer',
        message: 'No hardware decoder',
      );
    });
    await expectLater(PacketPlayer.open(), throwsA(isA<PlatformException>()));
  });
}
