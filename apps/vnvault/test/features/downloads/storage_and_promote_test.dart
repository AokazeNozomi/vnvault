import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/features/downloads/downloads_controller.dart';
import 'package:vnvault/features/downloads/downloads_model.dart';
import 'package:vnvault/features/downloads/downloads_view.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/settings/storage_section.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault_client/validation.dart';

import '../../support/admin_console_harness.dart';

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

  test('promoteStaged and removeStaged invalidate matching providers', () async {
    final server = ConsoleHarness();
    var overviewLoads = 0;
    var inboxLoads = 0;
    var libraryLoads = 0;
    final container = ProviderContainer(
      overrides: [
        ...server.overrides().cast(),
        adminOverviewProvider.overrideWith((ref) async {
          overviewLoads++;
          return const AdminOverview();
        }),
        adminInboxProvider(1).overrideWith((ref) async {
          inboxLoads++;
          return const StoreInbox(
            configured: true,
            items: [],
            count: '0',
            more: false,
          );
        }),
        libraryProvider.overrideWithBuild((ref, controller) async {
          libraryLoads++;
          return (novels: const <Novel>[], refreshing: false, stale: false);
        }),
      ],
    );
    addTearDown(container.dispose);

    await container.read(adminOverviewProvider.future);
    await container.read(adminInboxProvider(1).future);
    await container.read(libraryProvider.future);
    expect((overviewLoads, inboxLoads, libraryLoads), (1, 1, 1));

    const file = StagedFile(
      id: 'abc',
      sha256:
          'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
      stamp: 'stamp',
      modified: '2026-01-01T00:00:00Z',
    );
    await container
        .read(downloadsControllerProvider.notifier)
        .promoteStaged(
          const PromotionRequest(
            file: file,
            patch: true,
            targetName: 'PatchOne',
            entryId: 5,
          ),
        );
    await container.read(adminOverviewProvider.future);
    await container.read(adminInboxProvider(1).future);
    await container.read(libraryProvider.future);
    expect((overviewLoads, inboxLoads, libraryLoads), (2, 2, 1));

    await container
        .read(downloadsControllerProvider.notifier)
        .promoteStaged(
          const PromotionRequest(
            file: file,
            patch: false,
            targetName: 'GameOne',
          ),
        );
    await container.read(adminOverviewProvider.future);
    await container.read(adminInboxProvider(1).future);
    await container.read(libraryProvider.future);
    expect((overviewLoads, inboxLoads, libraryLoads), (3, 3, 2));
  });

  testWidgets(
    'staged verification, removal, damaged warning, and failure messages work',
    (tester) async {
      final server = ConsoleHarness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.pump(tester, const DownloadsView());

      await tapAndSettle(tester, find.text(t.verify));
      expect(server.operations.last.$2, item);
      expect(find.text(t.checksumVerified), findsOneWidget);

      server.damaged = true;
      await tapAndSettle(tester, find.text(t.verify));
      expect(find.text(t.checksumDamaged), findsOneWidget);

      // Failed staged deletion surfaces localized AdminMessageException.
      await tapAndSettle(tester, find.text(t.delete));
      await tapAndSettle(tester, inDialog(find.text(t.removeStagedTitle)).last);
      expect(find.text(t.stagedDeletionFailed), findsOneWidget);
      expect(server.staged, hasLength(1));

      // Cancel leaves staged item untouched; confirming deletes it.
      server.damaged = false;
      await tapAndSettle(tester, find.text(t.delete));
      await tapAndSettle(tester, inDialog(find.text('Cancel')));
      expect(server.staged, hasLength(1));

      await tapAndSettle(tester, find.text(t.delete));
      await tapAndSettle(tester, inDialog(find.text(t.removeStagedTitle)).last);
      expect(
        server.operations.where((op) => op.$1 == 'removeStaged').last.$2,
        item,
      );
      expect(server.staged, isEmpty);
      expect(find.text(t.noAttentionItems), findsOneWidget);
    },
  );

  testWidgets(
    'promote dialogs validate target names and entry IDs before calling promoteStaged',
    (tester) async {
      final server = ConsoleHarness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.pump(tester, const DownloadsView());

      await tapAndSettle(tester, find.text(t.installAsGame));
      await tester.enterText(inDialog(find.byType(TextFormField)), '../escape');
      await tapAndSettle(
        tester,
        inDialog(find.widgetWithText(FilledButton, t.installAsGame)),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged'), isEmpty);

      await tester.enterText(inDialog(find.byType(TextFormField)), 'MyGame');
      await tapAndSettle(
        tester,
        inDialog(find.widgetWithText(FilledButton, t.installAsGame)),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged').single.$2,
        {...item, 'destinationKind': 'game', 'targetName': 'MyGame'},
      );
      expect(find.text(t.stagedPromoted), findsOneWidget);

      await tapAndSettle(tester, find.text(t.applyPatch));
      final fields = inDialog(find.byType(TextFormField));
      await tester.enterText(fields.at(0), '0');
      await tester.enterText(fields.at(1), 'EnglishPatch');
      await tapAndSettle(
        tester,
        inDialog(find.widgetWithText(FilledButton, t.applyPatch)),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged'),
        hasLength(1),
      );

      await tester.enterText(fields.at(0), '42');
      await tapAndSettle(
        tester,
        inDialog(find.widgetWithText(FilledButton, t.applyPatch)),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged').last.$2, {
        ...item,
        'destinationKind': 'patch',
        'entryId': 42,
        'targetName': 'EnglishPatch',
      });
    },
  );

  testWidgets('StorageSection validates and imports Playnite JSON matches', (
    tester,
  ) async {
    final server = ConsoleHarness();
    await server.pump(
      tester,
      const SingleChildScrollView(child: StorageSection()),
    );

    // Exactly one hairline Divider separates library storage and Needs Attention (no double divider).
    expect(find.byType(Divider), findsOneWidget);
    expect(find.textContaining('capacity'), findsOneWidget);
    await tapAndSettle(tester, find.text(t.importMatches));
    await tester.enterText(
      inDialog(find.byType(TextFormField)),
      '[{"folder":"Title","vndbId":"v0"}]',
    );
    await tapAndSettle(tester, inDialog(find.text(t.confirm)));
    expect(find.text(t.invalidMatches), findsOneWidget);
    expect(server.lastImportedMatches, isNull);

    await tester.enterText(
      inDialog(find.byType(TextFormField)),
      '[{"folder":"JP/Game","vndbId":"v17","extra":true}]',
    );
    await tapAndSettle(tester, inDialog(find.text(t.confirm)));
    expect(server.lastImportedMatches, [
      {'folder': 'JP/Game', 'vndbId': 'v17'},
    ]);
    expect(find.text(t.matchesImported(count: 1)), findsOneWidget);
  });
}
