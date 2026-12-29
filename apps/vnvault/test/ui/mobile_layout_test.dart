import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';
import 'package:vnvault/features/settings/settings_chrome.dart';

import '../support/test_folder.dart';

void main() {
  for (final size in [const Size(402, 874), const Size(1376, 1032)]) {
    testWidgets(
      'local-first search, rotation and settings persistence at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final root = testFolder('vnvault-layout-');
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
        });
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

        await waitFor(find.text('Your library is empty.'));
        expect(find.text('Open offline'), findsNothing);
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
        await press(find.text('Settings').first);
        await waitFor(find.text('Not connected to a server'));
        expect(find.text('Not connected to a server').hitTestable(), findsOneWidget);
        const revision = String.fromEnvironment('VNV_REVISION');
        if (RegExp(r'^[0-9a-f]{40}$').hasMatch(revision)) {
          final build = find.text('VNVault · ${revision.substring(0, 12)}');
          expect(build.hitTestable(), findsOneWidget);
          expect(find.byTooltip(revision), findsOneWidget);
        } else {
          expect(find.textContaining('VNVault · '), findsNothing);
        }
        await press(find.text('Reduce transparency'));
        final toggle = find.widgetWithText(
          SettingsToggleRow,
          'Reduce transparency',
        );
        expect(tester.widget<SettingsToggleRow>(toggle).value, isTrue);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
