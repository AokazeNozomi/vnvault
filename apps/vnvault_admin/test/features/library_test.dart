import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../support/admin_harness.dart';
import '../support/cover_test_helpers.dart';

void main() {
  test('Playnite import validates each mapping and strips extra fields', () {
    expect(
      parsePlayniteMatches(
        '[{"folder":"JP/Title","vndbId":"v42","private":true}]',
      ),
      [
        {'folder': 'JP/Title', 'vndbId': 'v42'},
      ],
    );
    for (final invalid in [
      '[]',
      '{}',
      '[null]',
      '[{"folder":"","vndbId":"v42"}]',
      '[{"folder":"Title","vndbId":"v0"}]',
    ]) {
      expect(() => parsePlayniteMatches(invalid), throwsFormatException);
    }
  });

  testWidgets('the compact layout has a working library drawer', (
    tester,
  ) async {
    final server = Harness();
    await server.open(tester, width: 390);
    await tap(tester, find.byType(DrawerButton));
    await tap(
      tester,
      find.descendant(of: find.byType(Drawer), matching: find.text('Library')),
    );
    expect(find.textContaining('No games indexed'), findsOneWidget);
    expect(jsonDecode(server.requests.last.body), {'offset': 0});
  });

  testWidgets('reviewed cover requires both ratings on the exact preview', (
    tester,
  ) async {
    final server = Harness()
      ..includeTitle = true
      ..covers = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Manage'));
    await openDialog(tester, find.text('Choose SteamGridDB cover'));
    await openDialog(tester, find.byTooltip('Search'));
    await openDialog(tester, find.byTooltip('Details'));
    await tester.ensureVisible(find.text('Review cover'));
    await tester.tap(find.text('Review cover'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await waitForPreview(tester);
    final save = find.widgetWithText(FilledButton, 'Save cover');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).first);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).last);
    await tester.tap(find.byIcon(Icons.chevron_right).last);
    await tester.pump();
    await waitForPreview(tester);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).first);
    await openDialog(tester, find.byType(ChoiceChip).last);
    await tap(tester, save);
    expect(server.operations.where((o) => o.$1 == 'saveCover').single.$2, {
      'id': 5,
      'game': '123',
      'index': 1,
      'version': null,
      'digest': 'selection-1',
      'sexual': 0,
      'violence': 2,
    });
    expect(find.text('Cover updated.'), findsOneWidget);
  });

  testWidgets('errors inside TitleDetailsDialog render visibly in the dialog', (
    tester,
  ) async {
    final server = Harness()
      ..includeTitle = true
      ..rejectPatches = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Manage'));
    await tap(tester, inDialog(find.text('Patches')));
    expect(
      inDialog(
        find.text('This account or browser origin does not have access.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'TitleDetailsDialog shows loaded details title in header and hides Manage without entry id',
    (tester) async {
      final server = Harness()
        ..includeTitle = true
        ..detailsTitleOverride = 'Canonical Loaded Title';
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Library'));
      await tap(tester, find.text('Manage'));
      expect(
        inDialog(find.text('Canonical Loaded Title')),
        findsWidgets,
      );
      await tap(tester, find.text('Close'));

      final missingIdServer = Harness()
        ..includeTitle = true
        ..omitEntryId = true;
      await missingIdServer.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Library'));
      expect(find.text('Manage'), findsNothing);
    },
  );

  testWidgets(
    'VNDB search requires review and rejects a mismatched result ID',
    (tester) async {
      final server = Harness()
        ..includeTitle = true
        ..matchingRecord = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Library'));
      await tap(tester, find.text('Manage'));
      await openDialog(tester, find.text('Search VNDB'));
      await openDialog(tester, find.byTooltip('Search'));
      await openDialog(tester, find.byTooltip('Details'));
      expect(find.textContaining('no matching record'), findsOneWidget);
      expect(find.text('Use this match'), findsNothing);
      server.matchingRecord = true;
      await openDialog(tester, find.byTooltip('Details'));
      expect(server.matchedId, isNull);
      expect(find.text('Example studio'), findsOneWidget);
      await tap(tester, find.text('Use this match'));
      expect(server.matchedId, 'v17');
      expect(find.text('VNDB ID · v17'), findsOneWidget);
      await tap(tester, find.text('Close'));
    },
  );

  testWidgets('library mutations reload matches, titles and patch results', (
    tester,
  ) async {
    final server = Harness();
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Scan library'));
    await tap(tester, find.text('Manage'));
    await openDialog(tester, find.text('Match VNDB'));
    await tester.enterText(inDialog(find.byType(TextField)), 'v17');
    await tap(tester, find.text('Confirm'));
    expect(find.text('VNDB ID · v17'), findsOneWidget);
    await openDialog(tester, find.text('Edit title'));
    await tester.enterText(inDialog(find.byType(TextField)), 'Revised game');
    await tap(tester, find.text('Confirm'));
    await tap(tester, find.text('Patches'));
    await openDialog(tester, find.text('Compose'));
    await tap(tester, inDialog(find.text('Compose build')).last);
    expect(find.text('Verified 5 files'), findsOneWidget);
    await tap(tester, find.text('Close'));
    expect(find.text('Revised game'), findsOneWidget);
    expect(server.operations.where((op) => op.$1 == 'compose').single.$2, {
      'id': 5,
      'patch': 'Example overlay',
    });
  });
}
