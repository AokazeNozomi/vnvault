import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';

import '../../support/test_folder.dart';

void main() {
  testWidgets('A fresh install opens directly into the local-first shell', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final root = testFolder('vnvault-fresh');
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: root, startupCheck: () async => true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('All Games'), findsWidgets);
    expect(find.text('Connect Server'), findsOneWidget);
    expect(find.text('Open offline'), findsNothing);
    expect(find.text('Access token'), findsNothing);
    expect(find.text('Passphrase'), findsNothing);
    expect(find.byIcon(Icons.lock), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  test('Main labels meet 4.5:1 contrast on neutral dark and light surfaces', () {
    for (final colors in [AppColors.dark, AppColors.light]) {
      for (final foreground in [colors.ink, colors.muted]) {
        final l1 = foreground.computeLuminance();
        final l2 = colors.canvas.computeLuminance();
        final ratio = (l1 > l2 ? l1 + .05 : l2 + .05) /
            (l1 > l2 ? l2 + .05 : l1 + .05);
        expect(ratio, greaterThanOrEqualTo(4.5));
      }
    }
  });
  testWidgets('Japanese connect dialog and validation (no access token)', (
    tester,
  ) async {
    await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.ja));
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final root = testFolder('vnvault-ja');
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: root, startupCheck: () async => true),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('サーバーに接続'), findsOneWidget);
    expect(find.text('オフラインで開く'), findsNothing);
    await tester.tap(find.text('サーバーに接続'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('サーバーアドレス'), findsOneWidget);
    expect(find.text('アクセストークン'), findsNothing);
    final ssoButton = find.widgetWithText(FilledButton, 'ブラウザーでサインイン (SSO)');
    expect(tester.widget<FilledButton>(ssoButton).onPressed, isNotNull);
    await tester.tap(ssoButton);
    await tester.pump();
    expect(
      find.text('有効な HTTPS サーバーアドレスを入力してください（ローカルは HTTP 可）。'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  for (final (width, language) in [
    (390, AppLocale.en),
    (1280, AppLocale.en),
    (1280, AppLocale.ja),
  ]) {
    testWidgets(
      'Browse, search, open details and navigate at width $width in ${language.name}',
      (tester) async {
        await tester.runAsync(() => LocaleSettings.setLocale(language));
        addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
        final japanese = language == AppLocale.ja;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width.toDouble(), 800);
        addTearDown(tester.view.reset);
        final root = testFolder('vnvault-ui');
        late LibraryConnection connection;
        await tester.runAsync(() async {
          connection = await LibraryConnection.open(
            origin: Uri.parse('https://books.example'),
            root: root,
            key: '',
          );
        });
        addTearDown(() async {
          await connection.close();
        });
        final items = [
          Novel(1, 'Juniper', 'Juniper', false, {
            'id': 'v17',
            'description': 'Across the lake.',
            'length': 75,
            'tags': [
              {'name': 'Hidden twist', 'spoiler': 1},
            ],
          }),
          Novel(2, 'Bright Skies', 'Skies', true, {
            'developers': [
              {'name': 'Test Studio'},
            ],
          }),
          Novel(3, 'Juniper Deluxe', 'JP/Juniper', false, {
            'id': 'v17',
            'description': 'Deluxe edition.',
          }),
        ];
        final libraryDb = LibraryDatabase.memory();
        final workDb = WorkDatabase.memory();
        addTearDown(() async {
          await workDb.close();
          await libraryDb.close();
        });
        await tester.pumpWidget(
          TranslationProvider(
            child: ProviderScope(
              overrides: [
                connectionProvider.overrideWithValue(connection),
                gameRuntimeProvider.overrideWithValue(GameRuntime()),
                libraryDatabaseProvider.overrideWithValue(libraryDb),
                preferencesStoreProvider.overrideWithValue(libraryDb),
                saveMappingStoreProvider.overrideWithValue(libraryDb),
                workDatabaseProvider.overrideWithValue(workDb),
                libraryProvider.overrideWithBuild(
                  (ref, controller) async =>
                      (novels: items, refreshing: false, stale: false),
                ),
                settingsProvider.overrideWithBuild(
                  (ref, controller) => const Preferences(solid: true),
                ),
              ],
              child: MaterialApp(
                theme: buildAppTheme(Brightness.dark),
                debugShowCheckedModeBanner: false,
                builder: (_, child) => GlassTheme(
                  data: const GlassThemeData(),
                  child: InheritedGlassSurfaceStyle(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    child: child!,
                  ),
                ),
                home: AppShell(onDisconnect: () async {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Juniper'), findsWidgets);
        expect(find.text('Juniper Deluxe'), findsNothing);
        expect(find.text('Bright Skies'), findsWidgets);
        expect(find.textContaining('Private'), findsNothing);
        expect(tester.takeException(), isNull);
        if (japanese) {
          expect(find.text('すべてのゲーム'), findsWidgets);
          expect(find.byTooltip('カルーセル'), findsOneWidget);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Across the lake.'), findsOneWidget);
        expect(find.text(japanese ? '75分' : '75 min'), findsOneWidget);
        expect(find.text('Hidden twist'), findsNothing);
        final editions = find.byType(DropdownButton<int>);
        await tester.ensureVisible(editions.first);
        await tester.tap(editions.first);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('JP/Juniper').last);
        await tester.pumpAndSettle();
        expect(find.text('Juniper Deluxe'), findsWidgets);
        expect(find.text('Deluxe edition.'), findsOneWidget);
        expect(find.text('Across the lake.'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
        await tester.pumpAndSettle();
        expect(find.text('Deluxe edition.'), findsNothing);
        await tester.enterText(find.byType(TextField), 'Studio');
        await tester.pumpAndSettle();
        expect(find.text('Juniper'), findsNothing);
        expect(find.text('Bright Skies'), findsWidgets);
        if (width == 390) {
          for (final size in [const Size(874, 402), const Size(390, 800)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            final search = tester.widget<TextField>(find.byType(TextField));
            expect(search.controller!.text, 'Studio');
            expect(find.text('Juniper'), findsNothing);
            expect(find.text('Bright Skies'), findsWidgets);
            expect(tester.takeException(), isNull);
          }
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonRight1);
        await tester.pumpAndSettle();
        final installed = japanese ? 'インストール済み' : 'Installed';
        final downloads = japanese ? 'ダウンロード' : 'Downloads';
        final settings = japanese ? '設定' : 'Settings';
        if (GameRuntime.supported) {
          expect(find.text(installed), findsWidgets);
          if (japanese) {
            await tester.tap(find.text(downloads).first);
            await tester.pumpAndSettle();
            expect(find.text('ダウンロード待ちの項目はありません'), findsOneWidget);
          }
        } else {
          expect(find.byTooltip(installed), findsNothing);
          expect(find.text(installed), findsNothing);
          expect(find.text(downloads), findsWidgets);
        }
        await tester.tap(find.text(settings).first);
        await tester.pumpAndSettle();
        expect(find.text(settings), findsWidgets);
        if (japanese) expect(find.text('透明度を下げる'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
