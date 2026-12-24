import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_probe/main.dart' as probe;
import 'package:stream_probe/remote_input.dart';

/// Only run against a disposable controller session. Sends a click and a key.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final endpoint = Platform.environment['VNVAULT_TEST_HOST'];
  testWidgets('remote video decodes, forwards input and reconnects', (
    tester,
  ) async {
    probe.main();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to Selkies'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), endpoint!);
    await tester.enterText(fields.at(1), Platform.environment['SELKIES_USER']!);
    for (var i = 0; i < 2; i++) {
      await tester.enterText(
        fields.at(2),
        Platform.environment['SELKIES_PASSWORD']!,
      );
      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      final end = DateTime.now().add(const Duration(seconds: 20));
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 200));
        if (find.byType(PacketVideo).evaluate().isNotEmpty) {
          final player = tester
              .widget<PacketVideo>(find.byType(PacketVideo))
              .player;
          if (await player.decodedFrames >= 3) break;
        }
      }
      final video = tester.widget<PacketVideo>(find.byType(PacketVideo));
      expect(await video.player.decodedFrames, greaterThanOrEqualTo(3));
      final session = tester
          .widget<RemoteInput>(find.byType(RemoteInput))
          .session;
      expect(session.hasInput, isTrue);
      debugPrint(
        'Host ${i + 1} · ${video.player.decoder} · ${await video.player.decodedFrames} decoded · ${session.audioPackets} Opus',
      );
      await tester.tap(find.byType(PacketVideo));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Disconnect'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(PacketVideo), findsNothing);
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
    }
  }, skip: endpoint == null);
}
