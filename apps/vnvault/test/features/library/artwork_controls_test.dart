import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/features/library/artwork_controls_view.dart';

void main() {
  testWidgets('cover tint stays local and resets when the cover is hidden', (
    tester,
  ) async {
    final original = ThemeData.dark();
    final image = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const Color(0xffff4400), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final frame = await picture.toImage(8, 8);
      final png = await frame.toByteData(format: ui.ImageByteFormat.png);
      frame.dispose();
      picture.dispose();
      return MemoryImage(png!.buffer.asUint8List());
    });
    expect(image, isNotNull);
    Widget panel(ImageProvider? cover) => MaterialApp(
      theme: original,
      home: Scaffold(
        body: ArtworkControls(
          cover: cover,
          solid: true,
          child: const Text('Play'),
        ),
      ),
    );
    ColorScheme palette() =>
        Theme.of(tester.element(find.text('Play'))).colorScheme;
    await tester.pumpWidget(panel(null));
    expect(palette(), original.colorScheme);
    expect(
      tester.widget<GlassContainer>(find.byType(GlassContainer)).surfaceStyle,
      GlassSurfaceStyle.solid,
    );
    await tester.runAsync(() async {
      await precacheImage(image!, tester.element(find.text('Play')));
    });
    await tester.pumpWidget(panel(image));
    for (
      var i = 0;
      i < 50 && palette().primary == original.colorScheme.primary;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final colors = palette();
    expect(colors.primary, isNot(original.colorScheme.primary));
    final contrast =
        (colors.primary.computeLuminance() + .05) /
        (colors.onPrimary.computeLuminance() + .05);
    expect(contrast, greaterThanOrEqualTo(4.5));
    expect(
      Theme.of(tester.element(find.byType(ArtworkControls))).colorScheme,
      original.colorScheme,
    );
    await tester.pumpWidget(panel(null));
    expect(palette(), original.colorScheme);
  });
}
