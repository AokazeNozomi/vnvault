import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:stream_probe/main.dart' as probe;
import 'package:stream_probe/remote_view.dart';

void main() {
  for (final rate in SelkiesFrameRate.values) {
    testWidgets('probe requests ${rate.fps} fps on either transport', (
      tester,
    ) async {
      probe.main([if (rate == SelkiesFrameRate.fps60) '--60-fps']);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect to Selkies'));
      await tester.pumpAndSettle();
      final label = find.text('${rate.fps} fps requested');
      expect(label, findsOneWidget);
      await tester.ensureVisible(find.text('WebRTC'));
      await tester.tap(find.text('WebRTC'));
      await tester.pumpAndSettle();
      expect(find.text('Use software decoding'), findsNothing);
      expect(label, findsOneWidget);
      expect(
        tester.widget<RemoteView>(find.byType(RemoteView)).frameRate,
        rate,
      );
    });
  }
}
