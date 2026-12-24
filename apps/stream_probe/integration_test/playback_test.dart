import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:stream_probe/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final software in [false, true]) {
    testWidgets(
      'native ${software ? 'software' : 'hardware'} H.264 and texture lifecycle',
      (tester) async {
        final player = await PacketPlayer.open(
          audio: false,
          software: software,
        );
        try {
          await tester.pumpWidget(PacketVideo(player: player));
          expect(find.byType(Texture), findsOneWidget);
          expect(await probe(player), greaterThanOrEqualTo(3));
          final depth = await player.queueDepth;
          expect(depth.audio, 0);
          expect(depth.video, inInclusiveRange(0, 4));
          debugPrint('Decoded test pattern using ${player.decoder}');
          await tester.pumpWidget(const SizedBox());
        } finally {
          await player.close();
        }
      },
    );
  }

  testWidgets('accepts silent Opus packets alongside H.264', (tester) async {
    final player = await PacketPlayer.open(software: true);
    try {
      await expectLater(
        PacketPlayer.open(software: true),
        throwsA(isA<PlatformException>()),
      );
      // A 20 ms stereo Opus silence packet. No audio fixture or network needed.
      final silence = Uint8List.fromList([0xfc, 0xff, 0xfe]);
      for (var i = 0; i < 10; i++) {
        expect(player.pushAudio(silence), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await probe(player), greaterThanOrEqualTo(3));
    } finally {
      await player.close();
    }
  });
}
