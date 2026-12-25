import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/glass_controls.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';

void main() {
  for (final size in [const Size(402, 874), const Size(1376, 1032)]) {
    testWidgets(
      'offline search, rotation, disconnect and settings persistence at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final root = Directory.systemTemp.createTempSync('vnvault-layout-');
        addTearDown(() => root.deleteSync(recursive: true));
        await tester.pumpWidget(
          TranslationProvider(
            child: VNVault(support: root, startupCheck: () async => true),
          ),
        );

        Future<void> waitFor(Finder finder) async {
          for (var i = 0; i < 120 && finder.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(finder, findsWidgets);
          await tester.pump(const Duration(milliseconds: 450));
        }

        Future<void> press(Finder button) async {
          if (button.hitTestable().evaluate().isEmpty) {
            await tester.ensureVisible(button);
            await tester.pump();
          }
          await tester.tap(button);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 450));
        }

        const address = 'https://example.invalid';
        await waitFor(find.text('Open offline'));
        await tester.enterText(find.byType(TextField).first, address);
        for (var visit = 0; visit < 2; visit++) {
          await press(find.text('Open offline'));
          await waitFor(find.text('Your library is empty.'));
          await tester.enterText(find.byType(TextField), 'test search');
          await tester.pump();
          for (final rotated in [Size(size.height, size.width), size]) {
            tester.view.physicalSize = rotated;
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 450));
            expect(find.text('No matches'), findsOneWidget);
            expect(
              tester.widget<TextField>(find.byType(TextField)).controller?.text,
              'test search',
            );
            expect(tester.takeException(), isNull);
          }
          await press(find.byTooltip('Settings'));
          await waitFor(find.text('example.invalid'));
          const revision = String.fromEnvironment('VNV_REVISION');
          if (RegExp(r'^[0-9a-f]{40}$').hasMatch(revision)) {
            final build = find.text('VNVault · ${revision.substring(0, 12)}');
            expect(build.hitTestable(), findsOneWidget);
            expect(find.byTooltip(revision), findsOneWidget);
          } else {
            expect(find.textContaining('VNVault · '), findsNothing);
          }
          if (visit == 0) await press(find.text('Reduce transparency'));
          final toggle = find.widgetWithText(
            FocusableGlassSwitchRow,
            'Reduce transparency',
          );
          expect(tester.widget<FocusableGlassSwitchRow>(toggle).value, isTrue);
          await press(find.text('Disconnect'));
          await waitFor(find.text('Open offline'));
          await waitFor(find.text('$address/'));
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
