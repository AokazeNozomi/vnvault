import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Base64-encoded 1x1 transparent PNG used across cover preview widget tests.
const oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

/// Polls briefly for image decoding in `CoverPickerDialog` until rating chips appear.
Future<void> waitForPreview(
  WidgetTester tester, {
  int expectedChips = 4,
}) async {
  for (
    var attempt = 0;
    attempt < 40 && find.byType(ChoiceChip).evaluate().isEmpty;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.byType(ChoiceChip), findsNWidgets(expectedChips));
}
