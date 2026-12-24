import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final endpoint = Platform.environment['VNVAULT_TEST_RTC'];
  testWidgets('WebRTC renders remote video and opens the input channel', (
    tester,
  ) async {
    String? ended;
    var status = '';
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SelkiesPlayer(
          endpoint: Uri.parse(endpoint!),
          username: Platform.environment['SELKIES_USER'] ?? '',
          password: Platform.environment['SELKIES_PASSWORD'] ?? '',
          token: Platform.environment['SELKIES_TOKEN'] ?? '',
          webRtc: true,
          onStatus: (value) => status = value,
          onDisconnected: (value) => ended = value,
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline) && ended == null) {
      await tester.pump(const Duration(milliseconds: 200));
      if (status.endsWith('Control') && !status.contains('Connecting')) break;
    }
    expect(ended, isNull);
    expect(status, isNot(contains('Connecting')));
    expect(status, endsWith('Control'));
    expect(find.byType(RemoteInput), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, skip: endpoint == null);
}
