import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_probe/main.dart' as probe;

/// Only run against a disposable controller session. Sends a click and a key.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final endpoint = Platform.environment['VNVAULT_TEST_HOST'];
  testWidgets('remote video decodes, forwards input and reconnects', (
    tester,
  ) async {
    probe.main([
      if (Platform.environment['VNVAULT_TEST_60_FPS'] == '1') '--60-fps',
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to Selkies'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), endpoint!);
    await tester.enterText(fields.at(1), Platform.environment['SELKIES_USER']!);
    if (Platform.environment['VNVAULT_TEST_NO_AUDIO'] == '1') {
      await tester.ensureVisible(find.text('Audio'));
      await tester.tap(find.text('Audio'));
      await tester.pumpAndSettle();
    }
    String? status() {
      final label = find.byKey(const ValueKey('playback-status'));
      return label.evaluate().isEmpty ? null : tester.widget<Text>(label).data;
    }

    for (var i = 0; i < 2; i++) {
      await tester.enterText(
        fields.at(2),
        Platform.environment['SELKIES_PASSWORD']!,
      );
      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      // Opening the platform decoder may include a cold driver scan. Keep
      // that setup separate from the live host's video deadline.
      final startup = DateTime.now().add(const Duration(seconds: 60));
      while (find.byType(PacketVideo).evaluate().isEmpty &&
          DateTime.now().isBefore(startup)) {
        await tester.pump(const Duration(milliseconds: 200));
        if (find.text('Connect').evaluate().isNotEmpty) break;
      }
      expect(find.byType(PacketVideo), findsOneWidget, reason: status());
      // Include first-frame startup plus the separate decoder watchdog.
      final end = DateTime.now().add(const Duration(seconds: 50));
      var lastStatus = '';
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 200));
        final message = status();
        if (message != null && message != lastStatus) {
          debugPrint('Host ${i + 1} · $message');
          lastStatus = message;
        }
        if (find.byType(PacketVideo).evaluate().isEmpty) break;
        final player = tester
            .widget<PacketVideo>(find.byType(PacketVideo))
            .player;
        if (await player.decodedFrames >= 3) break;
      }
      expect(find.byType(PacketVideo), findsOneWidget, reason: status());
      final video = tester.widget<PacketVideo>(find.byType(PacketVideo));
      expect(await video.player.decodedFrames, greaterThanOrEqualTo(3));
      final session = tester
          .widget<RemoteInput>(find.byType(RemoteInput))
          .controls;
      expect(session.hasInput, isTrue);
      debugPrint(
        'Host ${i + 1} · ${video.player.decoder} · ${await video.player.decodedFrames} decoded',
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PacketVideo)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pump();
      expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.space), isTrue);
      final inputGeneration = session.inputGeneration;
      // Hold an input through detach. A disposable host can independently
      // verify that it sees a release before the next connection.
      for (var sample = 0; sample < 6; sample++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.tap(find.text('Disconnect'));
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(PacketVideo), findsNothing);
      expect(session.hasInput, isFalse);
      expect(session.inputGeneration, greaterThan(inputGeneration));
      expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
    }
  }, skip: endpoint == null);
}
