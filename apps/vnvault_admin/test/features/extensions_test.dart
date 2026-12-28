import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/translations.g.dart';

import '../support/admin_harness.dart';

void main() {
  testWidgets('extension state refreshes after a change', (tester) async {
    final server = Harness();
    await server.open(tester);
    await tap(tester, find.text('Extensions'));
    await tap(tester, find.text('Disable'));
    expect(server.enabled, isFalse);
    expect(find.text('Enable'), findsOneWidget);
    await tap(tester, find.text('Enable'));
    expect(server.enabled, isTrue);
    expect(
      server.operations
          .where((op) => op.$1 == 'configureApproved')
          .map((op) => op.$2),
      [
        for (final action in ['disable', 'enable'])
          {
            'id': 'metadata-vndb',
            'action': action,
            'expectedApproval': server.approval,
            'expectedRevision': server.revision,
          },
      ],
    );
  });

  testWidgets(
    'a stale removal confirmation preserves a replaced installation',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.text('Extensions'));
      await openDialog(tester, find.text('Remove'));
      expect(
        find.textContaining('https://catalog.example/index.json'),
        findsOneWidget,
      );
      // A reinstall or a credential change can preserve the exact manifest.
      server.revision = 'e' * 64;
      await tap(tester, inDialog(find.text('Remove extension')).last);
      expect(server.installed, isTrue);
      expect(
        find.textContaining('Review the current installation'),
        findsOneWidget,
      );
      expect(
        server.operations.where((op) => op.$1 == 'configureApproved').single.$2,
        {
          'id': 'metadata-vndb',
          'action': 'remove',
          'expectedApproval': 'a' * 64,
          'expectedRevision': 'd' * 64,
        },
      );
      await openDialog(tester, find.text('Remove'));
      await tap(tester, inDialog(find.text('Remove extension')).last);
      expect(server.installed, isFalse);
      expect(find.text('Remove'), findsNothing);
      expect(
        server.operations
            .where((op) => op.$1 == 'configureApproved')
            .last
            .$2['expectedRevision'],
        server.revision,
      );
    },
  );

  testWidgets(
    'missing review info surfaces localized AdminMessageException message',
    (tester) async {
      final server = Harness()..approval = '';
      await server.open(tester);
      await tap(tester, find.text('Extensions'));
      await tap(tester, find.text('Disable'));
      expect(find.text(t.extensions.missingReview), findsOneWidget);
      expect(
        server.operations.where((op) => op.$1 == 'configureApproved'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'metadata export stays obscured and lookup never changes a match',
    (tester) async {
      final server = Harness()
        ..includeMetadataExport = true
        ..available = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));
      await openDialog(tester, find.text('Import metadata'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await tester.enterText(
        find.byType(TextField),
        '[{"id":123,"gamename":"Example"}]',
      );
      await tap(tester, find.text('Confirm'));
      expect(find.text('Replace metadata'), findsOneWidget);
      await tap(tester, find.text('Look up'));
      await tester.enterText(find.byType(TextField), 'Example');
      await tester.pump();
      await tap(tester, find.byTooltip('Search'));
      await tap(tester, find.byTooltip('Details'));
      expect(find.text('Example studio'), findsOneWidget);
      expect(find.text('Use this match'), findsNothing);
      await tap(tester, find.text('Close'));
      expect(server.matchedId, isNull);
    },
  );

  testWidgets(
    'installation asks for approval of an operator-configured source',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));
      await tap(tester, find.text('bundled'));
      await openDialog(tester, find.text('Install'));
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      expect(server.includeSource, isFalse);
      await tap(tester, inDialog(find.text('Install extension')).last);
      expect(
        server.operations.where((op) => op.$1 == 'installApproved').single.$2,
        {
          'id': 'metadata-new',
          'url': 'bundled',
          'expectedDigest': 'b' * 64,
          'expectedApproval': 'a' * 64,
          'expectedRevision': null,
        },
      );
      expect(server.includeSource, isTrue);
      expect(find.text('Installed'), findsOneWidget);
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.text('Installed'), findsOneWidget);
      // A new permission set requires approval even at the same version.
      server.approval = 'c' * 64;
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.text('Update'), findsOneWidget);
      await openDialog(tester, find.text('Update'));
      server.revision = 'e' * 64;
      await tap(tester, inDialog(find.text('Update extension')).last);
      expect(
        server.operations
            .where((op) => op.$1 == 'installApproved')
            .last
            .$2['expectedRevision'],
        'd' * 64,
      );
      expect(find.text('Update'), findsOneWidget);
    },
  );

  testWidgets(
    'bundled extension dialogs show instructions and open official HTTPS links',
    (tester) async {
      final server = Harness()
        ..installed = false
        ..includeMetadataExport = true
        ..available = false
        ..extraExtensions.addAll([
          {
            'id': 'metadata-vndb',
            'name': 'VNDB',
            'version': '1.1.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'api.vndb.org',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
          {
            'id': 'metadata-steamgriddb',
            'name': 'SteamGridDB',
            'version': '1.0.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'www.steamgriddb.com',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
        ]);
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));

      // Bundled VNDB.
      await openDialog(tester, find.text('Connect').first);
      expect(inDialog(find.text(t.extensions.vndbCredentialHelp)), findsOneWidget);
      expect(inDialog(find.text('https://vndb.org/u/tokens')), findsOneWidget);
      await tap(
        tester,
        inDialog(
          find.byKey(const ValueKey('credential-link-https://vndb.org/u/tokens')),
        ),
      );
      expect(server.openedUrls.last, Uri.parse('https://vndb.org/u/tokens'));
      await tap(tester, inDialog(find.text('Cancel')));

      // Bundled SteamGridDB.
      await openDialog(tester, find.text('Connect').last);
      expect(
        inDialog(find.text(t.extensions.steamGridDbCredentialLabel)),
        findsOneWidget,
      );
      expect(
        inDialog(find.text(t.extensions.steamGridDbCredentialHelp)),
        findsOneWidget,
      );
      await tap(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://www.steamgriddb.com/profile/preferences/api',
            ),
          ),
        ),
      );
      expect(
        server.openedUrls.last,
        Uri.parse('https://www.steamgriddb.com/profile/preferences/api'),
      );
      await tap(tester, inDialog(find.text('Cancel')));

      // Bundled ErogameScape.
      await openDialog(tester, find.text('Import metadata'));
      expect(
        inDialog(find.text(t.extensions.erogamescapeExportHelp)),
        findsOneWidget,
      );
      await tap(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
            ),
          ),
        ),
      );
      expect(
        server.openedUrls.last,
        Uri.parse(
          'https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
        ),
      );
      await tap(tester, inDialog(find.text('Cancel')));
    },
  );

  testWidgets(
    'non-bundled extension with matching ID does not show bundled credential guide',
    (tester) async {
      final server = Harness()
        ..installed = false
        ..extraExtensions.add({
          'id': 'metadata-vndb',
          'name': 'Custom VNDB',
          'version': '1.0.0',
          'repository': 'https://third.example/index.json',
          'approval': 'a' * 64,
          'revision': 'd' * 64,
          'authHost': 'api.vndb.org',
          'enabled': true,
          'configured': false,
          'kind': 'metadata',
        });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));
      await openDialog(tester, find.text('Connect'));
      expect(inDialog(find.text(t.extensions.vndbCredentialHelp)), findsNothing);
      expect(
        inDialog(
          find.byKey(const ValueKey('credential-link-https://vndb.org/u/tokens')),
        ),
        findsNothing,
      );
      expect(
        inDialog(find.text(t.extensions.bearerCredentialLabel)),
        findsOneWidget,
      );
    },
  );
}
