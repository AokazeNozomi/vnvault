import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/translations.g.dart';
import 'package:vnvault_admin/features/auth/auth_controller.dart';
import 'package:vnvault_admin/features/library/library_controller.dart';
import 'package:vnvault_admin/features/overview/overview_controller.dart';
import 'package:vnvault_admin/features/overview/overview_model.dart';
import 'package:vnvault_admin/features/storage/storage_controller.dart';
import 'package:vnvault_admin/features/storage/storage_model.dart';
import 'package:vnvault_admin/features/stores/stores_controller.dart';

import '../support/admin_harness.dart';

void main() {
  test(
    'download and promoteStaged invalidate the matching providers',
    () async {
      final server = Harness()..includeTitle = true;
      var overviewLoads = 0;
      var inboxLoads = 0;
      var gamesLoads = 0;
      final container = ProviderContainer(
        overrides: [
          adminClientProvider.overrideWithValue(server.api),
          overviewProvider.overrideWith((ref) async {
            overviewLoads++;
            return const AdminOverview(
              storage: StorageInfo(),
              hosts: [],
              sessions: [],
              jobs: [],
              storeCount: 0,
            );
          }),
          inboxProvider(1).overrideWith((ref) async {
            inboxLoads++;
            return const StoreInbox(
              configured: true,
              items: [],
              count: '0',
              more: false,
            );
          }),
          gamesProvider(0).overrideWith((ref) async {
            gamesLoads++;
            return const [];
          }),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(server.api.close);

      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (1, 1, 1));

      await container
          .read(storesControllerProvider.notifier)
          .download(
            storeId: 'store-test',
            productId: 'product-1',
            snapshot: 'snapshot',
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (2, 2, 1));

      const file = StagedFile(
        id: 'abc',
        sha256:
            'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
        stamp: 'stamp',
        modified: '2026-01-01T00:00:00Z',
      );
      await container
          .read(storageControllerProvider.notifier)
          .promoteStaged(
            const PromotionRequest(
              file: file,
              patch: true,
              targetName: 'PatchOne',
              entryId: 5,
            ),
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (3, 3, 1));

      await container
          .read(storageControllerProvider.notifier)
          .promoteStaged(
            const PromotionRequest(
              file: file,
              patch: false,
              targetName: 'GameOne',
            ),
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (4, 4, 2));
    },
  );

  testWidgets(
    'storage verification, removal and inboxHelp refer to the reviewed stamp',
    (tester) async {
      final server = Harness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Storage'));
      expect(
        find.textContaining('leaves the staged archive in the inbox'),
        findsOneWidget,
      );
      await tap(tester, find.text('Verify checksum'));
      expect(server.operations.last.$2, item);
      expect(
        find.textContaining('matches its original SHA-256'),
        findsOneWidget,
      );
      server.damaged = true;
      await tap(tester, find.text('Verify checksum'));
      expect(find.textContaining('The checksum changed.'), findsOneWidget);
      server.damaged = false;
      await openDialog(tester, find.text('Delete staged file'));
      await tap(tester, inDialog(find.text('Cancel')));
      expect(server.staged, hasLength(1));
      await openDialog(tester, find.text('Delete staged file'));
      await tap(tester, inDialog(find.text('Delete staged file')).last);
      expect(
        server.operations.where((op) => op.$1 == 'removeStaged').single.$2,
        item,
      );
      expect(server.staged, isEmpty);
      expect(find.textContaining('no staged downloads'), findsOneWidget);
    },
  );

  testWidgets(
    'failed staged deletion surfaces localized AdminMessageException message',
    (tester) async {
      final server = Harness()..damaged = true;
      server.staged.add({
        'id': 'abc',
        'sha256': 'f' * 64,
        'stamp': 'stamp',
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Storage'));
      await openDialog(tester, find.text('Delete staged file'));
      await tap(tester, inDialog(find.text('Delete staged file')).last);
      expect(find.text(t.storage.deletionFailed), findsOneWidget);
    },
  );

  testWidgets(
    'storage promote dialogs validate inputs and submit promoteStaged',
    (tester) async {
      final server = Harness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Storage'));

      await openDialog(tester, find.text('Promote to library'));
      await tester.enterText(inDialog(find.byType(TextFormField)), '../escape');
      await openDialog(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote to library')),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged'), isEmpty);

      await tester.enterText(inDialog(find.byType(TextFormField)), 'MyGame');
      await tap(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote to library')),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged').single.$2,
        {...item, 'destinationKind': 'game', 'targetName': 'MyGame'},
      );
      expect(
        find.text('Staged file promoted into the library.'),
        findsOneWidget,
      );

      await openDialog(tester, find.text('Promote as patch'));
      final fields = inDialog(find.byType(TextFormField));
      await tester.enterText(fields.at(0), '0');
      await tester.enterText(fields.at(1), 'EnglishPatch');
      await openDialog(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote as patch')),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged'),
        hasLength(1),
      );

      await tester.enterText(fields.at(0), '42');
      await tap(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote as patch')),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged').last.$2, {
        ...item,
        'destinationKind': 'patch',
        'entryId': 42,
        'targetName': 'EnglishPatch',
      });
    },
  );
}
