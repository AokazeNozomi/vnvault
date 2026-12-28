import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/translations.g.dart';
import 'package:vnvault_admin/features/stores/stores_model.dart';

import '../support/admin_harness.dart';

void main() {
  testWidgets('mirroring requires selection and explicit confirmation', (
    tester,
  ) async {
    final server = await purchases(tester, width: 390);
    await tap(tester, find.text('Review selection'));
    expect(find.text('Download selected'), findsNothing);
    await tap(tester, inDialog(find.text('Game 2')));
    await tap(tester, find.text('Review selection'));
    expect(inDialog(find.text('Game 2')), findsOneWidget);
    expect(inDialog(find.text('Game 1')), findsNothing);
    await tap(tester, find.text('Cancel'));
    expect(server.downloads, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('only selected products across pages download, one at a time', (
    tester,
  ) async {
    final server = await purchases(tester);
    final pending = server.pending = Completer<void>();
    await tap(tester, inDialog(find.text('Game 3')));
    await tap(tester, inDialog(find.byTooltip('Next page')));
    await tap(tester, inDialog(find.text('Game 4')));
    expect(find.text('Selected · 2'), findsOneWidget);
    await tap(tester, find.text('Review selection'));
    expect(server.downloads, isEmpty);
    await tap(tester, find.text('Download selected'));
    expect(find.text('Downloading 1 of 2'), findsOneWidget);
    expect(server.downloads, [
      {'id': 'store-test', 'productId': 'product-3', 'snapshot': 'snapshot'},
    ]);
    pending.complete();
    await tester.pumpAndSettle();
    expect(server.downloads, [
      {'id': 'store-test', 'productId': 'product-3', 'snapshot': 'snapshot'},
      {'id': 'store-test', 'productId': 'product-4', 'snapshot': 'snapshot'},
    ]);
    expect(find.text('Staged in the server inbox · 2'), findsOneWidget);
    await tap(tester, find.text('Close'));
  });

  testWidgets('a failure pauses the batch and retry excludes staged files', (
    tester,
  ) async {
    final server = await purchases(tester);
    server.reject = 'product-2';
    await tap(tester, find.text('Select this page'));
    await tap(tester, find.text('Review selection'));
    await tap(tester, find.text('Download selected'));
    expect(find.text('product-2 · Unconfirmed'), findsOneWidget);
    expect(find.text('product-3 · Skipped'), findsOneWidget);
    expect(server.downloads, hasLength(2));
    server.reject = null;
    await tap(tester, find.text('Review remaining files'));
    expect(inDialog(find.text('Game 1')), findsNothing);
    expect(server.downloads, hasLength(2));
    await tap(tester, find.text('Download selected'));
    expect(server.downloads.map((row) => row['productId']), [
      'product-1',
      'product-2',
      'product-2',
      'product-3',
    ]);
    await tap(tester, find.text('Close'));
  });

  testWidgets(
    'stop leaves the current request intact and skips remaining files',
    (tester) async {
      final server = await purchases(tester);
      final pending = server.pending = Completer<void>();
      await tap(tester, find.text('Select this page'));
      await tap(tester, find.text('Review selection'));
      await tap(tester, find.text('Download selected'));
      await tap(tester, find.text('Stop after this file'));
      pending.complete();
      await tester.pumpAndSettle();
      expect(server.downloads, hasLength(1));
      expect(
        find.text('Stopped. Remaining files were skipped.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a new catalog snapshot cannot silently change the selection', (
    tester,
  ) async {
    final server = await purchases(tester);
    await tap(tester, find.text('Select this page'));
    server.snapshot = 'new';
    await tap(tester, inDialog(find.byTooltip('Next page')));
    expect(find.textContaining('This catalog changed.'), findsOneWidget);
    await tap(tester, find.text('Review selection'));
    expect(find.text('Download selected'), findsNothing);
    expect(server.downloads, isEmpty);
  });

  testWidgets('catalog-only stores do not expose downloads', (tester) async {
    final server = await purchases(tester, catalogOnly: true);
    expect(find.text('Mirror purchases'), findsNothing);
    expect(find.text('Download'), findsNothing);
    expect(server.downloads, isEmpty);
  });

  testWidgets('reviewed batch can move to Jobs, cancel, retry and refresh', (
    tester,
  ) async {
    final server = await purchases(tester);
    await tap(tester, inDialog(find.text('Game 2')));
    await tap(tester, find.text('Review selection'));
    await tap(tester, find.text('Queue on server'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.downloads, isEmpty);
    expect(server.operations.last.$1, 'queueDownloads');
    expect(server.operations.last.$2, {
      'id': 'store-test',
      'snapshot': 'snapshot',
      'productIds': ['product-2'],
    });
    await tap(tester, find.widgetWithText(ListTile, 'Jobs'));
    expect(find.text('Purchase product-2'), findsOneWidget);
    await openDialog(tester, find.text('Cancel download'));
    await tap(tester, inDialog(find.text('Cancel')));
    expect(server.jobs.single['state'], 'queued');
    await openDialog(tester, find.text('Cancel download'));
    await tap(tester, inDialog(find.text('Cancel download')).last);
    expect(server.jobs.single['state'], 'cancelled');
    expect(find.text('Retry download'), findsOneWidget);
    await openDialog(tester, find.text('Retry download'));
    await tap(tester, inDialog(find.text('Retry download')).last);
    await tap(tester, find.byTooltip('Refresh'));
    expect(find.text('Cancel download'), findsOneWidget);
    expect(
      server.operations.where((op) => op.$1 == 'retryDownload').single.$2,
      {'id': 'job-product-2'},
    );
    expect(
      server.operations.where((op) => op.$1 == 'cancelDownload').single.$2,
      {'id': 'job-product-2'},
    );
  });

  testWidgets('unknown queue result never automatically resubmits a batch', (
    tester,
  ) async {
    final server = await purchases(tester, width: 390);
    server.rejectQueue = true;
    await tap(tester, inDialog(find.text('Game 2')));
    await tap(tester, find.text('Review selection'));
    await tap(tester, find.text('Queue on server'));
    expect(
      find.textContaining('Check Jobs before trying again.'),
      findsOneWidget,
    );
    expect(
      server.operations.where((op) => op.$1 == 'queueDownloads'),
      hasLength(1),
    );
    expect(server.downloads, isEmpty);
  });

  testWidgets(
    'queue surfaces deterministic 400/403 errors instead of unknownQueue',
    (tester) async {
      final server = await purchases(tester);
      server
        ..rejectQueueStatus = 403
        ..rejectQueueBody = 'forbidden';
      await tap(tester, inDialog(find.text('Game 2')));
      await tap(tester, find.text('Review selection'));
      await tap(tester, find.text('Queue on server'));
      expect(find.text(t.common.forbidden), findsOneWidget);
      expect(find.text(t.stores.unknownQueue), findsNothing);
    },
  );

  testWidgets(
    'credentials bind to the reviewed destination even after a store replacement',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..externalStore = true
        ..catalogOnly = true
        ..available = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));
      await openDialog(tester, find.text('Connect'));
      expect(
        find.textContaining('Repository · https://third.example/index.json'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      expect(find.text('SteamID64:Web API key'), findsNothing);
      expect(find.text('Bearer token'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'synthetic');
      server.approval = 'b' * 64;
      await tap(tester, find.text('Confirm'));
      final submitted = server.operations
          .where((op) => op.$1 == 'credentialApproved')
          .single;
      expect(submitted.$2, {
        'id': 'store-steam',
        'credential': 'synthetic',
        'expectedApproval': 'a' * 64,
        'expectedRevision': 'd' * 64,
      });
      expect(server.available, isFalse);
      await openDialog(tester, find.text('Connect'));
      await tester.enterText(find.byType(TextField), 'synthetic');
      await tap(tester, find.text('Confirm'));
      expect(server.available, isTrue);
      await openDialog(tester, find.text('Disconnect'));
      expect(
        find.textContaining('Repository · https://third.example/index.json'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      server.revision = 'e' * 64;
      await tap(tester, inDialog(find.text('Clear credential')).last);
      expect(server.available, isTrue);
      expect(
        server.operations.where((op) => op.$1 == 'credentialApproved').last.$2,
        {
          'id': 'store-steam',
          'credential': '',
          'expectedApproval': 'b' * 64,
          'expectedRevision': 'd' * 64,
        },
      );
    },
  );

  testWidgets(
    'linked accounts mirror only explicitly approved items and show upload IDs',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..linkedPurchases = true;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));
      await tap(tester, find.text('Sync'));
      expect(find.text('Download'), findsOneWidget);
      await openDialog(tester, find.text('View uploads').first);
      expect(find.text('Upload ID · 42'), findsOneWidget);
      expect(find.text('Demo.zip'), findsOneWidget);
      await tap(tester, find.text('Close'));
      await tap(tester, find.text('Mirror purchases'));
      expect(inDialog(find.text('Game 1')), findsNothing);
      await tap(tester, find.text('Select this page'));
      await tap(tester, find.text('Review selection'));
      await tap(tester, find.text('Queue on server'));
      expect(server.operations.last.$2['productIds'], ['product-2']);
      await openDialog(tester, find.text('Disconnect'));
      await tap(tester, inDialog(find.text('Clear credential')).last);
      expect(server.available, isFalse);
      expect(find.text('Owned games'), findsNothing);
      expect(find.text('Browse'), findsNothing);
    },
  );

  testWidgets('StoreView resets selected account and page on credential replace', (
    tester,
  ) async {
    final server = Harness()
      ..includeStore = true
      ..linkedPurchases = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Stores'));
    await tap(tester, find.text('Browse'));
    await tap(tester, find.byTooltip('Next page'));
    expect(find.text('Page 2'), findsOneWidget);
    await openDialog(tester, find.text('Replace credential'));
    await tester.enterText(
      inDialog(find.byKey(const ValueKey('store-auth-credential'))),
      'new-token',
    );
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-confirm'))));
    expect(find.text('Owned games'), findsNothing);
    await tap(tester, find.text('Browse'));
    expect(find.text('Page 1'), findsOneWidget);
  });

  testWidgets(
    'Steam dialog validates inputs, saves legacy or JSON creds, and shows readiness hints',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..bundledSteam = true
        ..steamDepotAvailable = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));
      expect(
        find.textContaining('Server DepotDownloader is not configured'),
        findsOneWidget,
      );

      // Connect with username omitted -> legacy SteamID64:WebApiKey.
      await openDialog(tester, find.text('Replace credential'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000001',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'apiKey123',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      expect(
        server.operations
            .where((o) => o.$1 == 'credentialApproved')
            .last
            .$2['credential'],
        '76561198000000001:apiKey123',
      );

      // Reject leading '-' username, then submit structured JSON credential.
      await openDialog(tester, find.text('Replace credential'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000001',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'apiKey123',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-username'))),
        '-invalid',
      );
      await openDialog(tester, inDialog(find.text('Confirm')));
      expect(
        server.operations.where((o) => o.$1 == 'credentialApproved'),
        hasLength(1),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-username'))),
        'steam_reader',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      expect(
        jsonDecode(
          server.operations
                  .where((o) => o.$1 == 'credentialApproved')
                  .last
                  .$2['credential']
              as String,
        ),
        {
          'steamId': '76561198000000001',
          'apiKey': 'apiKey123',
          'username': 'steam_reader',
          'os': 'windows',
        },
      );

      // With DepotDownloader available but no username saved, show username hint.
      server.steamDepotAvailable = true;
      await tap(tester, find.byTooltip('Refresh'));
      expect(
        find.textContaining('Add a Steam username to enable depot downloads'),
        findsOneWidget,
      );
    },
  );

  testWidgets('PurchaseMirrorDialog surfaces typed 400 download failures', (
    tester,
  ) async {
    final server = await purchases(tester);
    server
      ..reject = 'product-2'
      ..rejectAsSessionRequired = true;
    await tap(tester, find.text('Select this page'));
    await tap(tester, find.text('Review selection'));
    await tap(tester, find.text('Download selected'));
    expect(find.text(t.common.downloadSteamSessionRequired), findsOneWidget);
  });

  testWidgets(
    'Stores renders multiple accounts, adds secondary Steam account with privateAppIds, and keeps credentials on edit',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..bundledSteam = true
        ..steamDepotAvailable = true
        ..storeAccounts = [
          {
            'id': 'default',
            'label': 'Main',
            'configured': true,
            'credentialInvalid': false,
            'canMirror': true,
            'canListUploads': false,
            'steamOs': 'windows',
            'steamUsername': 'main_user',
            'privateAppIds': ['1001'],
          },
          {
            'id': 'jp',
            'label': 'JP Alt',
            'configured': true,
            'credentialInvalid': false,
            'canMirror': false,
            'canListUploads': false,
            'steamOs': 'linux',
            'privateAppIds': <String>[],
          },
        ];
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));
      expect(find.text('Main (default)'), findsOneWidget);
      expect(find.text('JP Alt (jp)'), findsOneWidget);

      // Edit default account keeping saved SteamID64 + API key while adding a private App ID.
      await openDialog(tester, find.text('Replace credential').first);
      expect(find.textContaining('/data/steam'), findsOneWidget);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-private-app-ids'))),
        '1001, 2002',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      final editPayload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(editPayload.containsKey('account'), isFalse);
      expect(jsonDecode(editPayload['credential'] as String), {
        'keepCredentials': true,
        'username': 'main_user',
        'os': 'windows',
        'privateAppIds': ['1001', '2002'],
      });

      // Add a new secondary Steam account.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-account-label'))),
        'EU Deck',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000009',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'euKey99',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      final addPayload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(addPayload['account'], 'eu-deck');
      expect(addPayload['label'], 'EU Deck');
      expect(addPayload['credential'], '76561198000000009:euKey99');
    },
  );

  testWidgets(
    'Add account surfaces RPC errors via ActionButton.prepared and allows re-adding unoccupied default',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..bundledSteam = true
        ..steamDepotAvailable = true
        ..storeAccounts = [
          {
            'id': 'jp',
            'label': 'JP Alt',
            'configured': true,
            'credentialInvalid': false,
            'canMirror': false,
            'canListUploads': false,
            'steamOs': 'windows',
            'privateAppIds': <String>[],
          },
        ];
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // Re-adding 'default' must succeed when only 'jp' exists.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-account-label'))),
        'Primary',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-account-id'))),
        'default',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000001',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'defKey1',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      final payload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(payload.containsKey('account'), isFalse);
      expect(payload['label'], 'Primary');
      expect(payload['credential'], '76561198000000001:defKey1');

      // RPC error on Add account displays staleExtensionReview cleanly.
      server.revision = 'e' * 64;
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-account-label'))),
        'Extra',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000002',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'extKey2',
      );
      await tap(tester, inDialog(find.text('Confirm')));
      expect(find.text(t.common.staleExtensionReview), findsOneWidget);
    },
  );

  testWidgets(
    'StoreAuthDialog supports GOG OAuth, JAST login, DLsite login and itch.io dual mode',
    (tester) async {
      final server = Harness();
      server.extraExtensions.addAll([
        {
          'id': 'store-gog',
          'name': 'GOG',
          'version': '1.2.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'www.gog.com',
          'authMode': 'oauthCode',
          'oauthAvailable': true,
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
        {
          'id': 'store-jast',
          'name': 'JAST USA',
          'version': '2.0.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'app.jaststore.com',
          'authMode': 'emailPassword',
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
        {
          'id': 'store-dlsite',
          'name': 'DLsite',
          'version': '2.0.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'www.dlsite.com',
          'authMode': 'emailPassword',
          'dlsiteWorkerAvailable': true,
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
        {
          'id': 'store-itch',
          'name': 'itch.io',
          'version': '1.2.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'api.itch.io',
          'authMode': 'apiKeyOrOAuth',
          'oauthAvailable': true,
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
      ]);
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // GOG OAuth code flow
      await openDialog(tester, find.text('Connect').at(0));
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      expect(
        find.byKey(const ValueKey('store-auth-oauth-url')),
        findsOneWidget,
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
        'gog-code-42',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      var last = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(last['id'], 'store-gog');
      expect(jsonDecode(last['credential'] as String), {
        'auth': 'gog_oauth_code',
        'code': 'gog-code-42',
      });

      // JAST email + password login
      await openDialog(tester, find.text('Connect').at(1));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      last = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(last['id'], 'store-jast');
      expect(jsonDecode(last['credential'] as String), {
        'auth': 'jast_login',
        'email': 'jast@example.com',
        'password': 'jast-pw',
      });

      // DLsite loginId + password login (empty password must still fail validation)
      await openDialog(tester, find.text('Connect').at(2));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'dl-user',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(inDialog(find.text(t.common.valueRequired)), findsOneWidget);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'dl-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      last = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(last['id'], 'store-dlsite');
      expect(jsonDecode(last['credential'] as String), {
        'auth': 'dlsite_login',
        'loginId': 'dl-user',
        'password': 'dl-pw',
      });

      // itch.io OAuth PKCE toggle
      await openDialog(tester, find.text('Connect').at(3));
      await tap(tester, inDialog(find.text(t.extensions.authMethodOAuth)));
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
        'itch-code-7',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      last = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(last['id'], 'store-itch');
      expect(jsonDecode(last['credential'] as String), {
        'auth': 'itch_oauth_code',
        'code': 'itch-code-7',
        'state': 'pkce-state-1',
      });
    },
  );

  testWidgets(
    'StoreAuthDialog preserves per-tab controller inputs, surfaces OAuth errors, guards empty PKCE state, and gates itch OAuth copy',
    (tester) async {
      final server = Harness();
      server.extraExtensions.addAll([
        {
          'id': 'store-itch',
          'name': 'itch.io',
          'version': '1.2.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'api.itch.io',
          'authMode': 'apiKeyOrOAuth',
          'oauthAvailable': false,
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
        {
          'id': 'store-jast',
          'name': 'JAST USA',
          'version': '2.0.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'app.jaststore.com',
          'authMode': 'emailPassword',
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
        {
          'id': 'store-itch-oauth',
          'name': 'itch OAuth',
          'version': '1.2.0',
          'repository': 'bundled',
          'approval': server.approval,
          'revision': server.revision,
          'authHost': 'api.itch.io',
          'authMode': 'apiKeyOrOAuth',
          'oauthAvailable': true,
          'configured': false,
          'enabled': true,
          'kind': 'store',
        },
      ]);
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // itch.io with oauthAvailable == false shows API-key-only copy.
      await openDialog(tester, find.text('Connect').at(0));
      expect(inDialog(find.text(t.extensions.itchApiKeyHelp)), findsOneWidget);
      expect(inDialog(find.text(t.extensions.itchOAuthHelp)), findsNothing);
      await tap(tester, inDialog(find.text('Cancel')));

      // Switching tabs keeps visual input and submitted payload synced without leakage.
      await openDialog(tester, find.text('Connect').at(1));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'keep@example.com',
      );
      await tap(
        tester,
        inDialog(find.text(t.extensions.authMethodPurchaseExport)),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-export'))),
        '[{"id":"1"}]',
      );
      await tap(tester, inDialog(find.text(t.extensions.authMethodLogin)));
      final loginField = tester.widget<TextFormField>(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
      );
      expect(loginField.controller?.text, 'keep@example.com');
      await tap(tester, inDialog(find.text('Cancel')));

      // OAuth start failure surfaces errorReason (403 -> forbidden) rather than generic copy.
      server.rejectOAuthStatus = 403;
      await openDialog(tester, find.text('Connect').at(2));
      await tap(tester, inDialog(find.text(t.extensions.authMethodOAuth)));
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      expect(inDialog(find.text(t.common.forbidden)), findsOneWidget);

      // Empty PKCE state blocks submission.
      server
        ..rejectOAuthStatus = null
        ..oauthStateOverride = '';
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
        'itch-code-empty-state',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        inDialog(find.text(t.extensions.oauthStartFailed)),
        findsOneWidget,
      );
      expect(
        server.operations.where((o) => o.$1 == 'credentialApproved'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'JAST Connect 2FA opens dialog without refetching providers and connects on valid code',
    (tester) async {
      final server = Harness()
        ..available = false
        ..syncExtraExtensionConfigured = true
        ..requireJastTwoFactor = true
        ..jastTwoFactorState = 'st-1'
        ..jastTwoFactorMethods = const ['email']
        ..acceptJastTwoFactorCode = '123456';
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': false,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await openDialog(tester, find.text('Connect'));
      expect(
        inDialog(find.text(t.extensions.jastLoginHelp)),
        findsOneWidget,
      );
      final catalogsBeforeStep1 = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/catalog')
          .length;
      final storeFetchesBeforeStep1 = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/invoke')
          .length;

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      // 2FA dialog opens and neither extensionsProvider nor storeProvider refetched.
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/catalog')
            .length,
        catalogsBeforeStep1,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/invoke')
            .length,
        storeFetchesBeforeStep1,
      );

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '123456',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );

      expect(find.byType(AlertDialog), findsNothing);
      final creds = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .toList();
      expect(creds, hasLength(2));
      expect(jsonDecode(creds.last.$2['credential'] as String), {
        'auth': 'jast_two_factor',
        'state': 'st-1',
        'code': '123456',
      });
      expect(creds.last.$2['expectedApproval'], server.approval);
      expect(creds.last.$2['expectedRevision'], server.revision);
      expect(server.available, isTrue);
      expect(find.text('Connected'), findsOneWidget);
    },
  );

  testWidgets(
    'JAST 2FA invalid code shows inline error and stays open until right code succeeds',
    (tester) async {
      final server = Harness()
        ..available = false
        ..syncExtraExtensionConfigured = true
        ..requireJastTwoFactor = true
        ..jastTwoFactorState = 'st-1'
        ..acceptJastTwoFactorCode = '654321';
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': false,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await openDialog(tester, find.text('Connect'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '000000',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );

      expect(
        inDialog(
          find.text('Verification code was rejected. Check the code and try again.'),
        ),
        findsOneWidget,
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      expect(server.available, isFalse);

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '654321',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.available, isTrue);
      expect(find.text('Connected'), findsOneWidget);
    },
  );

  testWidgets(
    'JAST 2FA expired challenge shows inline error and disables verify button',
    (tester) async {
      final server = Harness()
        ..available = false
        ..requireJastTwoFactor = true
        ..jastTwoFactorState = 'st-exp'
        ..expireJastTwoFactor = true;
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': false,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await openDialog(tester, find.text('Connect'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '123456',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );

      expect(
        inDialog(
          find.text(
            'Verification expired or reached the attempt limit. Start sign-in again.',
          ),
        ),
        findsOneWidget,
      );
      final verifyButton = tester.widget<ButtonStyleButton>(
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );
      expect(verifyButton.onPressed, isNull);
    },
  );

  testWidgets(
    'JAST Add secondary account with 2FA preserves account/label and cancel leaves state unchanged',
    (tester) async {
      final server = Harness()
        ..requireJastTwoFactor = true
        ..jastTwoFactorState = 'st-2'
        ..acceptJastTwoFactorCode = '222333'
        ..storeAccounts = [
          {
            'id': 'default',
            'label': 'Main',
            'configured': true,
            'credentialInvalid': false,
            'canMirror': true,
            'canListUploads': false,
          },
        ];
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': true,
        'enabled': true,
        'kind': 'store',
        'accounts': server.storeAccounts,
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // Browse Main account so we can confirm Step 1 2FA does not refetch active
      // store/extension providers and cancelling 2FA on replace does not invoke onSaved.
      await tap(tester, find.text('Browse'));
      expect(find.text('Owned games'), findsOneWidget);
      final catalogCountBefore = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/catalog')
          .length;
      final storeInvokeCountBefore = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/invoke')
          .length;
      expect(storeInvokeCountBefore, greaterThan(0));

      await openDialog(tester, find.text('Replace credential'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'main@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'pw-main',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/catalog')
            .length,
        catalogCountBefore,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/invoke')
            .length,
        storeInvokeCountBefore,
      );
      await tap(tester, inDialog(find.text('Cancel')));
      expect(find.text('Owned games'), findsOneWidget);
      expect(server.storeAccounts, hasLength(1));

      // Now add secondary account and cancel Step 2 -> account list unchanged.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-account-label'))),
        'Alt JAST',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'alt@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'pw-alt',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      await tap(tester, inDialog(find.text('Cancel')));
      expect(server.storeAccounts, hasLength(1));
      expect(find.text('Alt JAST (alt-jast)'), findsNothing);

      // Add secondary account and complete Step 2 -> preserves account and label.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-account-label'))),
        'Alt JAST',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'alt@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'pw-alt',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '222333',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );

      final last = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(last['account'], 'alt-jast');
      expect(last['label'], 'Alt JAST');
      expect(jsonDecode(last['credential'] as String), {
        'auth': 'jast_two_factor',
        'state': 'st-2',
        'code': '222333',
      });
      expect(server.storeAccounts, hasLength(2));
      expect(find.text('Alt JAST (alt-jast)'), findsOneWidget);
    },
  );

  testWidgets(
    'JAST passwordless email-only sign-in opens magic-link dialog, handles pending without refetching, and completes',
    (tester) async {
      final server = Harness()
        ..available = true
        ..syncExtraExtensionConfigured = true
        ..jastTwoFactorState = 'st-ml-1'
        ..jastMagicLinkPairingNumber = 34
        ..jastMagicLinkPendingPolls = 1;
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': true,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // Activate storeProvider so we can assert zero refetch while pending.
      await tap(tester, find.text('Browse'));
      expect(find.text('Owned games'), findsOneWidget);

      await openDialog(tester, find.text('Replace credential'));
      expect(
        inDialog(find.text(t.extensions.jastPasswordOptionalLabel)),
        findsOneWidget,
      );
      final catalogsBeforeStep1 = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/catalog')
          .length;
      final storeInvokesBeforeStep1 = server.requests
          .where((r) => r.url.path == '/api/rpc/extension/invoke')
          .length;
      expect(storeInvokesBeforeStep1, greaterThan(0));

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      final startPayload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .single
          .$2;
      expect(jsonDecode(startPayload['credential'] as String), {
        'auth': 'jast_magic_link_start',
        'email': 'jast@example.com',
      });
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-pairing-number'))),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              inDialog(
                find.byKey(const ValueKey('store-two-factor-pairing-number')),
              ),
            )
            .data,
        '34',
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/catalog')
            .length,
        catalogsBeforeStep1,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/invoke')
            .length,
        storeInvokesBeforeStep1,
      );

      // First poll returns pending: true -> stays open, shows hint, no refetch.
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(inDialog(find.text(t.extensions.magicLinkPending)), findsOneWidget);
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-pairing-number'))),
        findsOneWidget,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/catalog')
            .length,
        catalogsBeforeStep1,
      );
      expect(
        server.requests
            .where((r) => r.url.path == '/api/rpc/extension/invoke')
            .length,
        storeInvokesBeforeStep1,
      );

      // Second poll returns {} -> closes dialog and shows connected.
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(find.byType(AlertDialog), findsNothing);
      final creds = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .toList();
      expect(creds, hasLength(3));
      expect(jsonDecode(creds.last.$2['credential'] as String), {
        'auth': 'jast_magic_link_poll',
        'state': 'st-ml-1',
      });
      expect(find.text('Connected'), findsOneWidget);
    },
  );

  testWidgets(
    'JAST magic-link dialog transitions in-place to TOTP code step and completes sign-in',
    (tester) async {
      final server = Harness()
        ..available = false
        ..syncExtraExtensionConfigured = true
        ..requireJastTwoFactor = true
        ..jastTwoFactorMode = 'magic_link'
        ..jastTwoFactorState = 'st-ml-2'
        ..jastTwoFactorCodeState = 'st-code-2'
        ..jastMagicLinkPairingNumber = 58
        ..jastMagicLinkTransitionsToCode = true
        ..acceptJastTwoFactorCode = '789012';
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': false,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await openDialog(tester, find.text('Connect'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      expect(
        tester
            .widget<Text>(
              inDialog(
                find.byKey(const ValueKey('store-two-factor-pairing-number')),
              ),
            )
            .data,
        '58',
      );

      // Poll returns mode: 'code' -> switches in-place to code input.
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-pairing-number'))),
        findsNothing,
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      expect(inDialog(find.text(t.extensions.twoFactorAppHelp)), findsOneWidget);
      expect(inDialog(find.text(t.extensions.twoFactorEmailHelp)), findsNothing);

      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '789012',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );

      expect(find.byType(AlertDialog), findsNothing);
      final creds = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .toList();
      expect(creds, hasLength(3));
      expect(jsonDecode(creds.last.$2['credential'] as String), {
        'auth': 'jast_two_factor',
        'state': 'st-code-2',
        'code': '789012',
      });
      expect(server.available, isTrue);
      expect(find.text('Connected'), findsOneWidget);
    },
  );

  testWidgets(
    'JAST magic-link expired poll shows inline error and disables poll button',
    (tester) async {
      final server = Harness()
        ..available = false
        ..requireJastTwoFactor = true
        ..jastTwoFactorMode = 'magic_link'
        ..jastTwoFactorState = 'st-ml-exp'
        ..jastMagicLinkPairingNumber = 42
        ..expireJastTwoFactor = true;
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': false,
        'enabled': true,
        'kind': 'store',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await openDialog(tester, find.text('Connect'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'jast-pw',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      expect(
        tester
            .widget<Text>(
              inDialog(
                find.byKey(const ValueKey('store-two-factor-pairing-number')),
              ),
            )
            .data,
        '42',
      );

      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );

      expect(
        inDialog(
          find.text(
            'Verification expired or reached the attempt limit. Start sign-in again.',
          ),
        ),
        findsOneWidget,
      );
      final pollButton = tester.widget<ButtonStyleButton>(
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(pollButton.onPressed, isNull);
    },
  );

  test('StoreCredentialSaveResult.fromJson validates magic_link pairingNumber and default mode', () {
    final defaultCode =
        StoreCredentialSaveResult.fromJson({
              'twoFactorRequired': true,
              'state': 'st-1',
              'methods': ['app'],
            })
            as StoreTwoFactorRequired;
    expect(defaultCode.mode, 'code');
    expect(defaultCode.pairingNumber, isNull);
    expect(defaultCode.pending, isFalse);

    for (final valid in [10, 99]) {
      final res =
          StoreCredentialSaveResult.fromJson({
                'twoFactorRequired': true,
                'mode': 'magic_link',
                'state': 'st-ml',
                'pairingNumber': valid,
                'pending': true,
              })
              as StoreTwoFactorRequired;
      expect(res.mode, 'magic_link');
      expect(res.pairingNumber, valid);
      expect(res.pending, isTrue);
    }

    for (final bad in [null, 9, 100, '34', 34.5]) {
      expect(
        () => StoreCredentialSaveResult.fromJson({
          'twoFactorRequired': true,
          'mode': 'magic_link',
          'state': 'st-ml',
          'pairingNumber': bad,
        }),
        throwsFormatException,
      );
    }
  });

  testWidgets(
    'JAST Add secondary account magic-link preserves account and label through poll and code transition and cancel is a no-op',
    (tester) async {
      final server = Harness()
        ..available = true
        ..requireJastTwoFactor = true
        ..jastTwoFactorMode = 'magic_link'
        ..jastTwoFactorState = 'st-sec-ml'
        ..jastTwoFactorCodeState = 'st-sec-code'
        ..jastMagicLinkPairingNumber = 27
        ..jastMagicLinkTransitionsToCode = true
        ..acceptJastTwoFactorCode = '456789'
        ..storeAccounts = [
          {
            'id': 'default',
            'label': 'Main',
            'configured': true,
            'credentialInvalid': false,
            'canMirror': true,
            'canListUploads': false,
          },
        ];
      server.extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': server.approval,
        'revision': server.revision,
        'authHost': 'app.jaststore.com',
        'authMode': 'emailPassword',
        'configured': true,
        'enabled': true,
        'kind': 'store',
        'accounts': server.storeAccounts,
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // Cancel secondary magic-link leaves account list unchanged.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-account-label'))),
        'Alt ML',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'alt-ml@example.com',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-pairing-number'))),
        findsOneWidget,
      );
      await tap(tester, inDialog(find.text('Cancel')));
      expect(server.storeAccounts, hasLength(1));
      expect(find.text('Alt ML (alt-ml)'), findsNothing);

      // Complete secondary magic-link -> code transition preserving account and label on both calls.
      await openDialog(tester, find.text('Add account'));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-account-label'))),
        'Alt ML',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'alt-ml@example.com',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(inDialog(find.text(t.extensions.twoFactorAppHelp)), findsOneWidget);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '456789',
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );
      expect(find.byType(AlertDialog), findsNothing);
      final creds = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .toList();
      expect(creds.last.$2['account'], 'alt-ml');
      expect(creds.last.$2['label'], 'Alt ML');
      expect(creds[creds.length - 2].$2['account'], 'alt-ml');
      expect(creds[creds.length - 2].$2['label'], 'Alt ML');
      expect(server.storeAccounts, hasLength(2));
    },
  );

  testWidgets(
    'Steam, itch.io, and GOG OAuth dialogs expose setup instructions and open HTTPS links',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..bundledSteam = true
        ..steamDepotAvailable = false
        ..available = false
        ..extraExtensions.addAll([
          {
            'id': 'store-itch',
            'name': 'itch.io',
            'version': '1.2.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'api.itch.io',
            'authMode': 'apiKeyOrOAuth',
            'oauthAvailable': false,
            'enabled': true,
            'configured': false,
            'kind': 'store',
          },
          {
            'id': 'store-gog',
            'name': 'GOG',
            'version': '1.2.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'www.gog.com',
            'authMode': 'oauthCode',
            'oauthAvailable': true,
            'enabled': true,
            'configured': false,
            'kind': 'store',
          },
        ]);
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      // Steam dialog links.
      await openDialog(tester, find.text('Connect').at(2));
      expect(inDialog(find.text(t.extensions.steamApiKeyHelp)), findsOneWidget);
      await tap(
        tester,
        inDialog(
          find.byKey(
            const ValueKey('credential-link-https://steamcommunity.com/dev/apikey'),
          ),
        ),
      );
      await tap(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://store.steampowered.com/account/',
            ),
          ),
        ),
      );
      expect(server.openedUrls, [
        Uri.parse('https://steamcommunity.com/dev/apikey'),
        Uri.parse('https://store.steampowered.com/account/'),
      ]);
      await tap(tester, inDialog(find.text('Cancel')));

      // itch.io API key dialog link.
      await openDialog(tester, find.text('Connect').at(0));
      expect(inDialog(find.text(t.extensions.itchApiKeyHelp)), findsOneWidget);
      expect(inDialog(find.text(t.extensions.itchApiKeysLink)), findsOneWidget);
      await tap(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://itch.io/user/settings/api-keys',
            ),
          ),
        ),
      );
      expect(
        server.openedUrls.last,
        Uri.parse('https://itch.io/user/settings/api-keys'),
      );
      await tap(tester, inDialog(find.text('Cancel')));

      // GOG OAuth open link button.
      await openDialog(tester, find.text('Connect').at(1));
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      await tap(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-open'))),
      );
      expect(
        server.openedUrls.last,
        Uri.parse('https://auth.gog.com/auth?client_id=test'),
      );
      await tap(tester, inDialog(find.text('Cancel')));
    },
  );

  testWidgets(
    'Steam Browse shows unsynced empty state, inline Sync refreshes, and re-clicking Browse reloads',
    (tester) async {
      final server = Harness()
        ..includeStore = true
        ..bundledSteam = true
        ..unsyncedCatalog = true;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Stores'));

      await tap(tester, find.text('Browse'));
      expect(find.text(t.stores.notSyncedYet), findsOneWidget);
      expect(find.byKey(const ValueKey('owned-games-sync')), findsOneWidget);
      expect(find.text(t.stores.noPurchases), findsNothing);

      final cachedCallsBefore = server.requests
          .where((r) => r.body.contains('"operation":"cached"'))
          .length;
      await tap(tester, find.byKey(const ValueKey('owned-games-sync')));
      expect(find.text('Game 1'), findsOneWidget);
      expect(find.text(t.stores.notSyncedYet), findsNothing);

      // Re-clicking Browse on the already-selected Steam account refetches.
      await tap(tester, find.text('Browse'));
      final cachedCallsAfter = server.requests
          .where((r) => r.body.contains('"operation":"cached"'))
          .length;
      expect(cachedCallsAfter, greaterThan(cachedCallsBefore));
    },
  );
}
