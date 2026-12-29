import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/platform.dart';
import 'package:vnvault/core/shelf_entry.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/downloads/downloads_controller.dart';
import 'package:vnvault/features/downloads/downloads_view.dart';
import 'package:vnvault/features/library/details_view.dart';
import 'package:vnvault/features/library/library_view.dart';
import 'package:vnvault/features/settings/hosts_section.dart';
import 'package:vnvault/features/stores/stores_controller.dart';
import 'package:vnvault/features/stores/stores_model.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/admin_console_harness.dart';

class _TestStoresController extends StoresController {
  _TestStoresController(this._initial);
  final StoresState _initial;

  @override
  StoresState build() => _initial;

  @override
  Future<void> selectStore(String storeId) async {}
}

class _GatedOverviewHarness extends ConsoleHarness {
  _GatedOverviewHarness() : super(isWeb: true, isAdmin: true);

  final overviewCalls = <Completer<String>>[];

  @override
  Future<String> handleAdminExecute(String action, String payload) {
    if (action == 'overview') {
      final completer = Completer<String>();
      overviewCalls.add(completer);
      return completer.future;
    }
    return super.handleAdminExecute(action, payload);
  }
}

class _StoreDetailHarness extends ConsoleHarness {
  _StoreDetailHarness() : super(isWeb: true, isAdmin: true);

  bool failHide = false;

  @override
  Future<String> handleAdminExecute(String action, String payload) async {
    if (action == 'hideStoreItem' && failHide) {
      throw StateError('hide failed');
    }
    if (action == 'queueDownloads') {
      operations.add((action, jsonDecode(payload) as Map<String, dynamic>));
      return jsonEncode({'count': 1});
    }
    return super.handleAdminExecute(action, payload);
  }
}

void main() {
  testWidgets('hosts and sessions require confirmation before detaching or stopping', (
    tester,
  ) async {
    final server = ConsoleHarness()
      ..hosts.add({'id': 'h1', 'name': 'Desk Host', 'status': 'online'})
      ..sessions.add({
        'id': 'host-1',
        'title': 'Session 1',
        'state': 'attached',
        'generation': 'generation-1',
      });
    await server.pump(tester, const SingleChildScrollView(child: HostsSection()));

    expect(find.text('Desk Host'), findsOneWidget);
    expect(find.text('Session 1'), findsOneWidget);

    await tapAndSettle(tester, find.text('Stop'));
    await tapAndSettle(tester, inDialog(find.text('Cancel')));
    expect(server.sessions, hasLength(1));

    await tapAndSettle(tester, find.text(t.detachShort));
    server.generation = 'generation-2';
    await tapAndSettle(tester, inDialog(find.text('Detach controller')).last);
    expect(server.operations.where((op) => op.$1 == 'detach').single.$2, {
      'id': 'host-1',
      'generation': 'generation-1',
    });

    await tapAndSettle(tester, find.text('Stop'));
    await tapAndSettle(tester, inDialog(find.text('Stop session')).last);
    expect(server.operations.where((op) => op.$1 == 'stop').single.$2, {
      'id': 'host-1',
      'generation': 'generation-2',
    });
    expect(find.text(t.noOpenSessions), findsOneWidget);
  });

  testWidgets(
    'DownloadsView shows server jobs, cancel/retry, Needs Attention enrichment, and Scan Library',
    (tester) async {
      final server = ConsoleHarness()
        ..jobs.addAll([
          {
            'id': 'j-active',
            'label': 'store-steam · 220',
            'state': 'queued',
            'canCancel': true,
            'submittedAt': '2026-01-01T00:00:00Z',
          },
          {
            'id': 'j-fail',
            'label': 'store-steam · 330',
            'state': 'failed',
            'reason': 'steam_session_required',
            'submittedAt': '2026-01-01T00:00:00Z',
            'finishedAt': '2026-01-01T00:01:00Z',
          },
        ])
        ..staged.addAll([
          {
            'id': 's1',
            'sha256': 'a' * 64,
            'stamp': 'stamp-1',
            'bytes': 2048,
            'modified': '2026-01-02T00:00:00Z',
            'title': 'Example Novel',
            'store': 'store-dlsite',
            'account': 'main',
            'productId': 'RJ123456',
            'attentionReason': 'destinationExists',
          },
          {
            'id': 's2',
            'sha256': 'b' * 64,
            'stamp': 'stamp-2',
            'bytes': 512,
            'modified': '2026-01-02T00:00:00Z',
            'attentionReason': 'patchOrNonGame',
          },
          {
            'id': 's3',
            'sha256': 'c' * 64,
            'stamp': 'stamp-3',
            'bytes': 512,
            'modified': '2026-01-02T00:00:00Z',
            'attentionReason': 'importFailed',
          },
        ]);

      await server.pump(tester, const DownloadsView(), webOverride: false);

      expect(
        find.text(t.thisDevice),
        isDesktop ? findsOneWidget : findsNothing,
      );
      expect(find.text(t.serverStoreDownloads), findsOneWidget);
      expect(find.text(t.needsAttention), findsOneWidget);
      expect(find.textContaining(t.downloadSteamSessionRequired), findsOneWidget);
      expect(find.text('Example Novel'), findsOneWidget);
      expect(find.text('store-dlsite · main'), findsOneWidget);
      expect(find.text(t.attentionDestinationExists), findsOneWidget);
      expect(find.text(t.attentionPatchOrNonGame), findsOneWidget);
      expect(find.text(t.attentionImportFailed), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DownloadsView)),
      );
      final counts = container.read(downloadCountsProvider);
      expect(counts.activeServerCount, 1);
      expect(counts.attentionCount, 3);
      expect(counts.totalBadge, 4);

      // Cancel then retry active job.
      await tapAndSettle(tester, find.text(t.cancelDownload));
      await tapAndSettle(tester, inDialog(find.text('Cancel')));
      expect(server.jobs.first['state'], 'queued');
      await tapAndSettle(tester, find.text(t.cancelDownload));
      await tapAndSettle(tester, inDialog(find.text(t.cancelDownload)).last);
      expect(server.jobs.first['state'], 'cancelled');
      await tapAndSettle(tester, find.text(t.retryDownload));
      await tapAndSettle(tester, inDialog(find.text(t.retryDownload)).last);
      expect(server.jobs.first['state'], 'queued');

      // Scan Library action.
      await tapAndSettle(tester, find.text(t.scanLibrary));
      expect(
        server.operations.any((op) => op.$1 == 'rescan'),
        isTrue,
      );
      expect(find.text(t.libraryScanned(count: 7)), findsOneWidget);
    },
  );

  testWidgets(
    'DownloadsView shows neutral empty-state card for non-admin Web users',
    (tester) async {
      final server = ConsoleHarness(isWeb: true, isAdmin: false);
      await server.pump(tester, const DownloadsView());

      expect(find.text(t.thisDevice), findsNothing);
      expect(find.text(t.serverStoreDownloads), findsNothing);
      expect(find.text(t.downloadsUnavailableTitle), findsOneWidget);
      expect(find.text(t.downloadsUnavailableBody), findsOneWidget);
    },
  );

  testWidgets(
    'DownloadsView shows neutral empty-state card for non-admin iOS users',
    (tester) async {
      final server = ConsoleHarness(isWeb: false, isAdmin: false);
      await server.pump(tester, const DownloadsView());

      expect(find.text(t.thisDevice), findsNothing);
      expect(find.text(t.serverStoreDownloads), findsNothing);
      expect(find.text(t.downloadsUnavailableTitle), findsOneWidget);
      expect(find.text(t.downloadsUnavailableBody), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'DownloadsView renders live server download progress and adaptive polling refreshes inbox on completion',
    (tester) async {
      final server = ConsoleHarness(isWeb: true, isAdmin: true)
        ..jobs.add({
          'id': 'j-run',
          'store': 'store-dlsite',
          'account': 'default',
          'productId': 'RJ123456',
          'title': 'Live DLsite Work',
          'label': 'store-dlsite · RJ123456',
          'state': 'running',
          'phase': 'downloading',
          'downloadedBytes': 512 * 1024,
          'totalBytes': 1024 * 1024,
          'progress': 0.5,
          'part': 2,
          'parts': 3,
          'canCancel': true,
          'submittedAt': '2026-01-01T00:00:00Z',
        });

      await server.pump(tester, const DownloadsView());

      expect(find.text('Live DLsite Work'), findsOneWidget);
      expect(find.textContaining('store-dlsite · RJ123456'), findsOneWidget);
      expect(find.text(t.downloadPhaseDownloading), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.5);
      expect(find.textContaining('Part 2/3'), findsOneWidget);
      expect(find.textContaining('50%'), findsOneWidget);
      expect(find.textContaining('512.0 KiB / 1.0 MiB'), findsOneWidget);

      final initialOverviewCalls = server.operations
          .where((op) => op.$1 == 'overview')
          .length;
      final initialInboxCalls = server.operations
          .where((op) => op.$1 == 'inbox')
          .length;

      // Mark the job complete before the 2s active poll fires.
      server.jobs[0] = {
        'id': 'j-run',
        'store': 'store-dlsite',
        'account': 'default',
        'productId': 'RJ123456',
        'title': 'Live DLsite Work',
        'label': 'store-dlsite · RJ123456',
        'state': 'complete',
        'bytes': 1024 * 1024,
        'sha256': 'a' * 64,
        'submittedAt': '2026-01-01T00:00:00Z',
        'finishedAt': '2026-01-01T00:00:02Z',
      };
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      final afterActivePollOverview = server.operations
          .where((op) => op.$1 == 'overview')
          .length;
      final afterActivePollInbox = server.operations
          .where((op) => op.$1 == 'inbox')
          .length;
      expect(afterActivePollOverview, greaterThan(initialOverviewCalls));
      expect(afterActivePollInbox, greaterThan(initialInboxCalls));

      // Now idle: should NOT poll again after 2s, only after 15s.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        server.operations.where((op) => op.$1 == 'overview').length,
        afterActivePollOverview,
      );
      await tester.pump(const Duration(seconds: 13));
      await tester.pumpAndSettle();
      expect(
        server.operations.where((op) => op.$1 == 'overview').length,
        greaterThan(afterActivePollOverview),
      );
    },
  );

  testWidgets(
    'DetailsView.store and LibraryView show active store download progress and prevent duplicate queue',
    (tester) async {
      final entry = StoreShelfEntry(
        storeId: 'store-dlsite',
        accountId: 'default',
        productId: 'RJ123456',
        title: 'Progress Work',
        owned: true,
        installed: false,
        hidden: false,
        snapshot: 'a' * 64,
        metadata: const {},
      );
      final server = ConsoleHarness(isWeb: true, isAdmin: true)
        ..jobs.add({
          'id': 'j-store',
          'store': 'store-dlsite',
          'account': 'default',
          'productId': 'RJ123456',
          'title': 'Progress Work',
          'label': 'store-dlsite · RJ123456',
          'state': 'running',
          'phase': 'packing',
          'downloadedBytes': 3 * 1024 * 1024,
          'totalBytes': 4 * 1024 * 1024,
          'progress': 0.75,
          'canCancel': true,
          'submittedAt': '2026-01-01T00:00:00Z',
        });
      await server.pump(tester, DetailsView.store(entry: entry));

      final detailBar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(detailBar.value, 0.75);
      expect(find.textContaining(t.downloadPhasePacking), findsOneWidget);
      expect(find.textContaining('75%'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, t.downloadingToServer),
      );
      expect(button.onPressed, isNull);

      final storesState = StoresState(
        stores: const [
          LinkedStore(
            id: 'store-dlsite',
            name: 'DLsite',
          ),
        ],
        catalogs: {
          'store-dlsite': StoreCatalogSlice(
            items: [entry],
            hasSynced: true,
          ),
        },
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DetailsView)),
      );
      expect(container.read(adminOverviewProvider).hasValue, isTrue);

      await tester.pumpWidget(
        TranslationProvider(
          child: ProviderScope(
            overrides: [
              ...server.overrides().cast(),
              storesControllerProvider.overrideWith(
                () => _TestStoresController(storesState),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              darkTheme: buildAppTheme(Brightness.dark),
              themeMode: ThemeMode.dark,
              home: const Scaffold(
                body: LibraryView(
                  source: StoreSource(storeId: 'store-dlsite', name: 'DLsite'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final shelfBar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(shelfBar.value, 0.75);
    },
  );

  test(
    'stale adminOverview response does not overwrite active-job tracking or skip inbox invalidation',
    () async {
      final server = _GatedOverviewHarness();
      final container = ProviderContainer(
        overrides: server.overrides().cast(),
      );
      addTearDown(container.dispose);

      // Keep adminInboxProvider(1) and adminOverviewProvider alive.
      var inboxBuilds = 0;
      container.listen(
        adminInboxProvider(1),
        (_, _) {},
        fireImmediately: true,
      );
      final overviewSub = container.listen(
        adminOverviewProvider,
        (_, _) {},
        fireImmediately: true,
      );
      await container.read(adminInboxProvider(1).future);
      inboxBuilds = server.operations.where((op) => op.$1 == 'inbox').length;

      // Poll #1 starts while queue is empty.
      expect(server.overviewCalls, hasLength(1));

      // Invalidate -> Poll #2 starts and finishes FIRST with j-2 running.
      container.invalidate(adminOverviewProvider);
      await Future<void>.delayed(Duration.zero);
      expect(server.overviewCalls, hasLength(2));
      server.overviewCalls[1].complete(
        jsonEncode({
          'jobs': [
            {
              'id': 'j-2',
              'label': 'store-dlsite · RJ123456',
              'state': 'running',
              'submittedAt': '2026-01-01T00:00:00Z',
            },
          ],
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(overviewSub.read().requireValue.jobs.single.id, 'j-2');

      // Stale Poll #1 resolves LATE with empty jobs — must NOT clobber tracking!
      server.overviewCalls[0].complete(jsonEncode({'jobs': const <Object>[]}));
      await Future<void>.delayed(Duration.zero);

      // Poll #3 finishes with j-2 complete -> MUST invalidate adminInboxProvider.
      container.invalidate(adminOverviewProvider);
      await Future<void>.delayed(Duration.zero);
      expect(server.overviewCalls, hasLength(3));
      server.overviewCalls[2].complete(
        jsonEncode({
          'jobs': [
            {
              'id': 'j-2',
              'label': 'store-dlsite · RJ123456',
              'state': 'complete',
              'submittedAt': '2026-01-01T00:00:00Z',
              'finishedAt': '2026-01-01T00:00:02Z',
            },
          ],
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await container.read(adminInboxProvider(1).future);

      expect(
        server.operations.where((op) => op.$1 == 'inbox').length,
        greaterThan(inboxBuilds),
      );
    },
  );

  testWidgets(
    'DetailsView.store shows toggleHidden errors during active download and clears storeQueued once active job ends',
    (tester) async {
      final entry = StoreShelfEntry(
        storeId: 'store-dlsite',
        accountId: 'default',
        productId: 'RJ123456',
        title: 'Status Work',
        owned: true,
        installed: false,
        hidden: false,
        snapshot: 'a' * 64,
        metadata: const {},
      );
      final server = _StoreDetailHarness()..failHide = true;
      await server.pump(tester, DetailsView.store(entry: entry));

      // Queue download -> shows t.storeQueued initially.
      await tapAndSettle(tester, find.text(t.downloadToServer));
      expect(find.text(t.storeQueued), findsOneWidget);

      // Active job arrives -> t.storeQueued disappears.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DetailsView)),
      );
      server.jobs.add({
        'id': 'j-status',
        'store': 'store-dlsite',
        'account': 'default',
        'productId': 'RJ123456',
        'title': 'Status Work',
        'label': 'store-dlsite · RJ123456',
        'state': 'running',
        'phase': 'downloading',
        'downloadedBytes': 1024,
        'totalBytes': 2048,
        'progress': 0.5,
        'canCancel': true,
        'submittedAt': '2026-01-01T00:00:00Z',
      });
      container.invalidate(adminOverviewProvider);
      await tester.pumpAndSettle();
      expect(find.text(t.storeQueued), findsNothing);

      // toggleHidden() failure while activeJob != null MUST show t.error immediately.
      await tapAndSettle(tester, find.text(t.hideItem));
      expect(find.text(t.error), findsOneWidget);

      // Job completes -> t.storeQueued MUST NOT reappear.
      server.jobs[0] = {
        ...server.jobs[0],
        'state': 'complete',
        'finishedAt': '2026-01-01T00:00:02Z',
      };
      container.invalidate(adminOverviewProvider);
      await tester.pumpAndSettle();
      expect(find.text(t.storeQueued), findsNothing);
    },
  );
}
