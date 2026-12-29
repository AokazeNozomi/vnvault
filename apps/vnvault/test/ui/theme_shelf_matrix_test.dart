import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/core/local_workspace_database.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_view.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/art.dart';

import '../support/fakes.dart';

final _pixelPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  for (final brightness in [Brightness.dark, Brightness.light]) {
    final modeName = brightness == Brightness.dark ? 'Dark' : 'Light';
    final expectedCanvas = brightness == Brightness.dark
        ? const Color(0xFF0B0B0D)
        : const Color(0xFFF5F5F7);
    final expectedSurface = brightness == Brightness.dark
        ? const Color(0xFF131316)
        : const Color(0xFFFFFFFF);
    final expectedInk = brightness == Brightness.dark
        ? const Color(0xFFF4F4F6)
        : const Color(0xFF111114);

    Future<void> pumpAndVerify(
      WidgetTester tester, {
      required Size size,
      required bool expectIosBackdropGroup,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      final localDb = LocalWorkspaceDatabase.memory();
      addTearDown(localDb.close);
      final database = FakeLibraryDatabase();
      final connection = FakeLibraryConnection(online: true);
      final novel = Novel(1, 'Tide Letters', 'tide-letters', false, {
        'id': 'v1',
        'developers': [
          {'name': 'Cove Studio'},
        ],
        'reviewedCover': {
          'bytes': _pixelPngBase64,
          'sexual': 0,
          'violence': 0,
        },
      });
      await precacheTestImage(MemoryImage(base64Decode(_pixelPngBase64)));

      final logs = <String>[];
      final previousDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };

      try {
        await tester.pumpWidget(
          TranslationProvider(
            child: ProviderScope(
              overrides: [
                hasServerConnectionProvider.overrideWithValue(true),
                isAdminProvider.overrideWithValue(false),
                isPrivateVaultProvider.overrideWithValue(false),
                optionalLocalWorkspaceDatabaseProvider.overrideWithValue(
                  localDb,
                ),
                connectionProvider.overrideWithValue(connection),
                gameRuntimeProvider.overrideWithValue(GameRuntime()),
                preferencesStoreProvider.overrideWithValue(database),
                initialPreferencesProvider.overrideWithValue(
                  const Preferences(solid: false),
                ),
                libraryProvider.overrideWithBuild(
                  (ref, controller) async => (
                    novels: [novel],
                    refreshing: false,
                    stale: false,
                  ),
                ),
                transfersControllerProvider.overrideWithBuild(
                  (ref, controller) => (
                    queue: const [],
                    active: null,
                    progress: null,
                    downloadedBytes: null,
                    totalBytes: null,
                  ),
                ),
              ],
              child: MaterialApp(
                theme: buildAppTheme(Brightness.light),
                darkTheme: buildAppTheme(Brightness.dark),
                themeMode: brightness == Brightness.dark
                    ? ThemeMode.dark
                    : ThemeMode.light,
                builder: (context, child) => AppBackdropScope(
                  child: GlassTheme(
                    data: GlassThemeData(
                      accentColor: AppColors.of(context).primaryBg,
                    ),
                    child: InheritedGlassSurfaceStyle(
                      surfaceStyle: GlassSurfaceStyle.glass,
                      child: child!,
                    ),
                  ),
                ),
                home: AppShell(onDisconnect: () async {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      } finally {
        debugPrint = previousDebugPrint;
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(LibraryView), findsOneWidget);

      final colors = AppColors.of(tester.element(find.byType(LibraryView)));
      expect(colors.canvas, expectedCanvas);
      expect(colors.surface, expectedSurface);
      expect(colors.ink, expectedInk);

      final covers = find.byType(GameBoxCover);
      expect(covers, findsOneWidget);
      final aspect = tester.widget<AspectRatio>(
        find.descendant(of: covers, matching: find.byType(AspectRatio)),
      );
      expect(aspect.aspectRatio, closeTo(2 / 3, 0.001));
      expect(
        find.descendant(of: covers, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: covers, matching: find.byType(Text)),
        findsNothing,
      );

      if (expectIosBackdropGroup) {
        expect(find.byType(BackdropGroup), findsOneWidget);
      }

      expect(
        logs.where((line) {
          final lower = line.toLowerCase();
          return (lower.contains('liquid_glass') &&
                  lower.contains('backdrop')) ||
              lower.contains('multi-backdrop') ||
              lower.contains('multiple backdrop') ||
              lower.contains('backdropgroup');
        }),
        isEmpty,
        reason: 'Unexpected liquid_glass/backdrop warnings: ${logs.join('\n')}',
      );
    }

    testWidgets(
      '$modeName theme 390x844 iOS renders single BackdropGroup and neutral tokens cleanly',
      (tester) => pumpAndVerify(
        tester,
        size: const Size(390, 844),
        expectIosBackdropGroup: true,
      ),
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      '$modeName theme 1280x800 desktop renders neutral tokens and 2:3 cover cleanly',
      (tester) => pumpAndVerify(
        tester,
        size: const Size(1280, 800),
        expectIosBackdropGroup: false,
      ),
    );
  }
}
