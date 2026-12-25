import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:integration_test/integration_test.dart';
import 'package:stream_probe/measurements.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final endpoint = Platform.environment['VNVAULT_TEST_RTC'];
  testWidgets('WebRTC renders remote video and opens the input channel', (
    tester,
  ) async {
    String? ended;
    var status = '';
    final audio = Platform.environment['VNVAULT_TEST_NO_AUDIO'] != '1';
    final recording = ProbeRecording.fromEnvironment(audio: audio);
    final samples = <PlaybackSample>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SelkiesPlayer(
          endpoint: Uri.parse(endpoint!),
          username: Platform.environment['SELKIES_USER'] ?? '',
          password: Platform.environment['SELKIES_PASSWORD'] ?? '',
          token: Platform.environment['SELKIES_TOKEN'] ?? '',
          webRtc: true,
          audio: audio,
          onStatus: (value) => status = value,
          onSample: (sample) {
            recording?.add(sample);
            samples.add(sample);
          },
          onDisconnected: (value) => ended = value,
        ),
      ),
    );
    // The player enforces the media deadline after native initialization.
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(deadline) && ended == null) {
      await tester.pump(const Duration(milliseconds: 200));
      if (status.endsWith('Control') && samples.length >= 3) break;
    }
    debugPrint('Host · $status · ${samples.length} samples');
    expect(ended, isNull, reason: status);
    expect(status, isNot(contains('Connecting')));
    expect(status, endsWith('Control'));
    // Assert outside the periodic callback while no tester pump is active.
    expect(samples.length, greaterThanOrEqualTo(3));
    for (final sample in samples) {
      expect(sample.webRtc, isTrue);
      expect(sample.width, greaterThan(0));
      expect(sample.height, greaterThan(0));
    }
    expect(find.byType(RemoteInput), findsOneWidget);
    final session = tester
        .widget<RemoteInput>(find.byType(RemoteInput))
        .session;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(session.hasInput, isFalse);
    await recording?.finish();
  }, skip: endpoint == null);
}
