import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/app/home.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';
import 'package:vnvault/ui/art.dart';

String _goldenDirectory() {
  if (Platform.isLinux) return 'linux/';
  if (!Platform.isMacOS) return '';
  // The Mac runner has two tabs. macOS 26 and 27 also rasterize the
  // bundled icons differently, so keep an exact reference for each.
  final result = Process.runSync('/usr/bin/sw_vers', ['-productVersion']);
  if (result.exitCode != 0) throw StateError('Cannot identify macOS version');
  final major = int.parse((result.stdout as String).trim().split('.').first);
  return major >= 27 ? 'macos27/' : 'macos/';
}

void main() {
  late final String platform;
  setUpAll(() async {
    platform = _goldenDirectory();
    // Use the launcher's icons instead of the host OS's missing-glyph boxes.
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  testWidgets('A fresh install shows only the normal connection form', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final root = Directory.systemTemp.createTempSync('vnvault-fresh');
    addTearDown(() => root.deleteSync(recursive: true));
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: root, startupCheck: () async => true),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('Open offline'), findsOneWidget);
    expect(find.text('Passphrase'), findsNothing);
    expect(find.byIcon(Icons.lock), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  test('Main labels meet 4.5:1 contrast on the night surface', () {
    for (final foreground in [mist, accent]) {
      expect(
        (foreground.computeLuminance() + .05) / (ink.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
  testWidgets('Japanese connection form and validation', (tester) async {
    await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.ja));
    addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    final root = Directory.systemTemp.createTempSync('vnvault-ja');
    addTearDown(() => root.deleteSync(recursive: true));
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: root, startupCheck: () async => true),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('サーバーアドレス'), findsOneWidget);
    expect(find.text('オフラインで開く'), findsOneWidget);
    await tester.ensureVisible(find.text('接続'));
    await tester.tap(find.text('接続'));
    await tester.pump();
    expect(find.text('プロフィールとアクセストークンを入力するか、オフラインで開いてください。'), findsOneWidget);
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
        late LibraryConnection connection;
        late Directory root;
        await tester.runAsync(() async {
          root = await Directory.systemTemp.createTemp('vnvault-ui');
          connection = await LibraryConnection.open(
            origin: Uri.parse('https://books.example'),
            root: root,
            key: '',
            runtime: GameRuntime(),
          );
        });
        addTearDown(() async {
          await connection.close();
          await root.delete(recursive: true);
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
                libraryDatabaseProvider.overrideWithValue(libraryDb),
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
                theme: ThemeData.dark(),
                debugShowCheckedModeBanner: false,
                builder: (_, child) => GlassTheme(
                  data: const GlassThemeData(),
                  child: InheritedGlassSurfaceStyle(
                    surfaceStyle: GlassSurfaceStyle.solid,
                    child: child!,
                  ),
                ),
                home: Home(onDisconnect: () async {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Juniper'), findsOneWidget);
        expect(find.text('Juniper Deluxe'), findsNothing);
        expect(find.text('Bright Skies'), findsOneWidget);
        expect(find.textContaining('Private'), findsNothing);
        expect(tester.takeException(), isNull);
        if (!japanese) {
          await expectLater(
            find.byType(Home),
            matchesGoldenFile('goldens/${platform}library_$width.png'),
          );
        } else {
          expect(find.text('ライブラリ'), findsOneWidget);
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
        expect(find.text('Juniper Deluxe'), findsOneWidget);
        expect(find.text('Deluxe edition.'), findsOneWidget);
        expect(find.text('Across the lake.'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
        await tester.pumpAndSettle();
        expect(find.text('Deluxe edition.'), findsNothing);
        await tester.enterText(find.byType(TextField), 'Studio');
        await tester.pumpAndSettle();
        expect(find.text('Juniper'), findsNothing);
        expect(find.text('Bright Skies'), findsOneWidget);
        if (width == 390) {
          for (final size in [const Size(874, 402), const Size(390, 800)]) {
            tester.view.physicalSize = size;
            await tester.pumpAndSettle();
            final search = tester.widget<TextField>(find.byType(TextField));
            expect(search.controller!.text, 'Studio');
            expect(find.text('Juniper'), findsNothing);
            expect(find.text('Bright Skies'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonRight1);
        await tester.pumpAndSettle();
        final installed = japanese ? 'インストール済み' : 'Installed';
        final settings = japanese ? '設定' : 'Settings';
        if (GameRuntime.supported) {
          expect(find.text(installed), findsOneWidget);
          if (japanese) {
            await tester.tap(find.byTooltip('ダウンロード'));
            await tester.pumpAndSettle();
            expect(find.text('ダウンロード待ちの項目はありません'), findsOneWidget);
          }
          await tester.tap(find.byTooltip(settings));
          await tester.pumpAndSettle();
        } else {
          expect(find.byTooltip(installed), findsNothing);
          expect(
            find.byTooltip(japanese ? 'ダウンロード' : 'Downloads'),
            findsNothing,
          );
        }
        expect(find.text(settings), findsOneWidget);
        if (japanese) expect(find.text('透明度を下げる'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }
}
