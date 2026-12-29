import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/platform.dart';
import 'package:vnvault/features/downloads/downloads_controller.dart';
import 'package:vnvault/features/downloads/downloads_view.dart';
import 'package:vnvault/features/settings/hosts_section.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/admin_console_harness.dart';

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
}
