import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/translations.g.dart';
import 'package:vnvault_admin/ui/error_reason.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../support/admin_harness.dart';

void main() {
  testWidgets('hosts and sessions require confirmation before stopping', (
    tester,
  ) async {
    final server = Harness()..includeSessions = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Hosts & sessions'));
    await openDialog(tester, find.text('Stop'));
    await tap(tester, inDialog(find.text('Cancel')));
    expect(server.includeSessions, isTrue);
    await openDialog(tester, find.text('Detach'));
    server.generation = 'generation-2';
    await tap(tester, inDialog(find.text('Detach controller')).last);
    expect(server.operations.where((op) => op.$1 == 'detach').single.$2, {
      'id': 'host-1',
      'generation': 'generation-1',
    });
    await openDialog(tester, find.text('Stop'));
    await tap(tester, inDialog(find.text('Stop session')).last);
    expect(server.operations.where((op) => op.$1 == 'stop').single.$2, {
      'id': 'host-1',
      'generation': 'generation-2',
    });
    expect(find.text('No open sessions.'), findsOneWidget);
  });

  testWidgets('localized failure reasons render in errorReason and Jobs', (
    tester,
  ) async {
    expect(
      errorReason(ServerpodClientBadRequest('steam_session_required')),
      t.common.downloadSteamSessionRequired,
    );
    expect(
      errorReason(ServerpodClientBadRequest('content_denied')),
      t.common.downloadContentDenied,
    );

    final server = Harness()
      ..jobs.add({
        'id': 'j1',
        'label': 'store-steam · 220',
        'state': 'failed',
        'reason': 'steam_session_required',
        'submittedAt': '2026-01-01T00:00:00Z',
        'finishedAt': '2026-01-01T00:01:00Z',
      });
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Jobs'));
    expect(
      find.textContaining(t.common.downloadSteamSessionRequired),
      findsOneWidget,
    );
  });

  test('localizedDownloadFailure formats store session and DLsite challenge errors', () {
    expect(
      localizedDownloadFailure('store_session_expired'),
      t.common.downloadStoreSessionExpired,
    );
    expect(
      localizedDownloadFailure('dlsite_challenge_required'),
      t.common.downloadDlsiteChallengeRequired,
    );
  });
}
