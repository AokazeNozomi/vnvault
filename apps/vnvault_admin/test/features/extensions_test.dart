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
}
