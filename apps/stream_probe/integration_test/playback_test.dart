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
    testWidgets(
      'a single ${software ? 'software' : 'hardware'} keyframe displays without more packets',
      (tester) async {
        final player = await PacketPlayer.open(
          software: software,
          audio: false,
        );
        try {
          final bars = await rootBundle.load('assets/bars.h264');
          final bytes = Uint8List.sublistView(bars);
          final original = Uint8List.fromList(bytes);
          expect(player.pushVideo(bytes), isTrue);
          final wait = Stopwatch()..start();
          while (await player.decodedFrames == 0 &&
              wait.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
          expect(await player.decodedFrames, 1);
          expect(bytes, orderedEquals(original));
        } finally {
          await player.close();
        }
      },
    );
  }

  // One full-band stereo CELT frame per packet (RFC 6716 section 3.1).
  // The payload decodes to silence at each supported duration.
  for (final (ms, toc) in const [(5, 0xec), (10, 0xf4), (20, 0xfc)]) {
    testWidgets('accepts $ms ms Opus silence alongside H.264', (tester) async {
      final bars = await rootBundle.load('assets/bars.h264');
      final player = await PacketPlayer.open(software: true);
      try {
        await expectLater(
          PacketPlayer.open(software: true),
          throwsA(isA<PlatformException>()),
        );
        final silence = Uint8List.fromList([toc, 0xff, 0xfe]);
        Future<void> sendSilence() async {
          for (var i = 0; i < 10; i++) {
            expect(player.pushAudio(silence), isTrue, reason: '$ms ms Opus');
            await Future<void>.delayed(Duration(milliseconds: ms));
          }
        }

        expect(player.pushVideo(Uint8List.sublistView(bars)), isTrue);
        final (frames, _) = await (probe(player), sendSilence()).wait;
        expect(frames, greaterThanOrEqualTo(3));
        final wait = Stopwatch()..start();
        while ((await player.queueDepth).audio != 0 &&
            wait.elapsed < const Duration(seconds: 3)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect((await player.queueDepth).audio, 0, reason: '$ms ms Opus');
        // Unlike queueDepth, the frames call also checks the pipeline error bus.
        expect(await player.decodedFrames, greaterThanOrEqualTo(frames));
      } finally {
        await player.close();
      }
    });
  }
}
