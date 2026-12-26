import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:integration_test/integration_test.dart';
import 'package:stream_probe/measurements.dart';

/// Only run against a disposable controller session. Sends a click and a key.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final endpoint = Platform.environment['VNVAULT_TEST_RTC'];
  testWidgets('WebRTC renders video and releases held input on detach', (
    tester,
  ) async {
    final token = Platform.environment['SELKIES_TOKEN'] ?? '';
    await _attach(tester, Uri.parse(endpoint!), token, 1);
    // A broker grant may be single-use. Reconnect with reusable credentials
    // only, in the same native process so this exercises renderer reattachment.
    if (token.isEmpty) {
      await _attach(tester, Uri.parse(endpoint), token, 2);
    }
  }, skip: endpoint == null);
}

Future<void> _attach(
  WidgetTester tester,
  Uri endpoint,
  String token,
  int attempt,
) async {
  String? ended;
  var status = '';
  final audio = Platform.environment['VNVAULT_TEST_NO_AUDIO'] != '1';
  final rate = Platform.environment['VNVAULT_TEST_60_FPS'] == '1'
      ? SelkiesFrameRate.fps60
      : SelkiesFrameRate.fps30;
  final recording = ProbeRecording.fromEnvironment(
    audio: audio,
    frameRate: rate,
  );
  final samples = <PlaybackSample>[];
  final user = Platform.environment['SELKIES_USER'] ?? '';
  final password = Platform.environment['SELKIES_PASSWORD'] ?? '';
  final auth = token.isNotEmpty
      ? SelkiesTokenAuth(token)
      : (user.isNotEmpty || password.isNotEmpty)
      ? SelkiesBasicAuth(username: user, password: password)
      : const SelkiesAnonymousAuth();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: SelkiesPlayer(
        endpoint: endpoint,
        auth: auth,
        webRtc: true,
        frameRate: rate,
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
  debugPrint('Host $attempt · $status · ${samples.length} samples');
  expect(ended, isNull, reason: status);
  expect(status, isNot(contains('Connecting')));
  expect(status, endsWith('Control'));
  // Assert outside the periodic callback while no tester pump is active.
  expect(samples.length, greaterThanOrEqualTo(3));
  for (final sample in samples) {
    expect(sample, isA<WebRtcPlaybackSample>());
    expect(sample.width, greaterThan(0));
    expect(sample.height, greaterThan(0));
  }
  expect(find.byType(RemoteInput), findsOneWidget);
  final session = tester.widget<RemoteInput>(find.byType(RemoteInput)).controls;
  expect(session.hasInput, isTrue);
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(RemoteInput)),
  );
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.up();
  await tester.pump();
  final inputGeneration = session.inputGeneration;
  expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.space), isTrue);
  try {
    // Hold Space through detach so the host can independently observe the
    // remote release before the local key goes up.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(ended, isNull, reason: status);
    expect(session.hasInput, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  } finally {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
  }
  expect(session.hasInput, isFalse);
  expect(session.inputGeneration, greaterThan(inputGeneration));
  await recording?.finish();
}
