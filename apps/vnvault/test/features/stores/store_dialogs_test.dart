import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/features/settings/stores_section.dart';
import 'package:vnvault/features/stores/stores_model.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/admin_console_harness.dart';

void main() {
  testWidgets(
    'credentials bind to reviewed destination even after store replacement',
    (tester) async {
      final server = ConsoleHarness()
        ..includeStore = true
        ..externalStore = true
        ..catalogOnly = true
        ..available = false;
      await server.pump(
        tester,
        const SingleChildScrollView(child: ConnectedStoresSection()),
      );
      await tapAndSettle(tester, find.text(t.connect));
      expect(
        find.textContaining('Repository · https://third.example/index.json'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      expect(find.text(t.bearerCredentialLabel), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'synthetic');
      server.approval = 'b' * 64;
      await tapAndSettle(tester, find.text(t.confirm));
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

      await tapAndSettle(tester, find.text(t.connect));
      await tester.enterText(find.byType(TextField), 'synthetic');
      await tapAndSettle(tester, find.text(t.confirm));
      expect(server.available, isTrue);

      // Healthy configured store hides Replace/Disconnect until Edit mode is enabled.
      expect(find.text(t.replaceCredential), findsNothing);
      expect(find.text(t.disconnect), findsNothing);
      await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
      await tapAndSettle(tester, find.text(t.disconnect));
      server.revision = 'e' * 64;
      await tapAndSettle(tester, inDialog(find.text(t.clearCredential)).last);
      expect(server.available, isTrue);

      // Disconnecting the last configured store inside the SAME mounted state
      // disarms Edit mode so reconnecting does not re-expose Disconnect automatically.
      final mountedState = tester.state(find.byType(ConnectedStoresSection));
      await tapAndSettle(tester, find.text(t.disconnect));
      await tapAndSettle(tester, inDialog(find.text(t.clearCredential)).last);
      expect(server.available, isFalse);
      expect(find.text(t.connect), findsOneWidget);
      expect(find.byKey(const ValueKey('stores-edit-button')), findsNothing);
      expect(
        identical(
          tester.state(find.byType(ConnectedStoresSection)),
          mountedState,
        ),
        isTrue,
      );

      await tapAndSettle(tester, find.text(t.connect));
      await tester.enterText(find.byType(TextField), 'reconnected');
      await tapAndSettle(tester, find.text(t.confirm));
      expect(server.available, isTrue);
      expect(
        identical(
          tester.state(find.byType(ConnectedStoresSection)),
          mountedState,
        ),
        isTrue,
      );
      expect(find.text(t.disconnect), findsNothing);
      expect(find.text(t.replaceCredential), findsNothing);
      expect(find.byKey(const ValueKey('stores-edit-button')), findsOneWidget);
    },
  );

  testWidgets('invalid store credential shows Replace in view mode without exposing Disconnect', (
    tester,
  ) async {
    final server = ConsoleHarness()
      ..extraExtensions.add({
        'id': 'store-gog',
        'name': 'GOG',
        'version': '1.2.1',
        'repository': 'bundled',
        'approval': 'a' * 64,
        'revision': 'd' * 64,
        'authHost': 'www.gog.com',
        'authMode': 'oauthCode',
        'oauthAvailable': true,
        'configured': true,
        'credentialInvalid': true,
        'enabled': true,
        'kind': 'store',
      });
    await server.pump(
      tester,
      const SingleChildScrollView(child: ConnectedStoresSection()),
    );
    expect(find.text(t.replaceCredential), findsOneWidget);
    expect(find.text(t.disconnect), findsNothing);
    await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
    expect(find.text(t.disconnect), findsOneWidget);
  });

  testWidgets(
    'Steam dialog validates inputs, saves legacy or JSON creds, and shows readiness hints',
    (tester) async {
      final server = ConsoleHarness()
        ..includeStore = true
        ..bundledSteam = true
        ..steamDepotAvailable = false;
      await server.pump(
        tester,
        const SingleChildScrollView(child: ConnectedStoresSection()),
      );
      expect(find.textContaining(t.steamDepotUnavailable), findsOneWidget);

      await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
      await tapAndSettle(tester, find.text(t.replaceCredential));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-id'))),
        '76561198000000001',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-api-key'))),
        'apiKey123',
      );
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
      expect(
        server.operations
            .where((o) => o.$1 == 'credentialApproved')
            .last
            .$2['credential'],
        '76561198000000001:apiKey123',
      );

      await tapAndSettle(tester, find.text(t.replaceCredential));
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
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
      expect(
        server.operations.where((o) => o.$1 == 'credentialApproved'),
        hasLength(1),
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-username'))),
        'steam_reader',
      );
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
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
    },
  );

  testWidgets(
    'Multi-account Steam keeps credentials on edit, adds secondary with privateAppIds, and allows unoccupied default',
    (tester) async {
      final server = ConsoleHarness()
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
            'steamOs': 'linux',
            'privateAppIds': const ['1001'],
          },
        ];
      await server.pump(
        tester,
        const SingleChildScrollView(child: ConnectedStoresSection()),
      );
      expect(find.text('JP Alt (jp)'), findsOneWidget);

      // Edit keeping saved SteamID64 + API key while adding private App ID.
      await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
      await tapAndSettle(tester, find.text(t.replaceCredential));
      expect(find.textContaining('/data/steam/accounts/jp'), findsOneWidget);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('steam-private-app-ids'))),
        '1001, 2002',
      );
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
      final editPayload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(editPayload['account'], 'jp');
      expect(jsonDecode(editPayload['credential'] as String), {
        'keepCredentials': true,
        'username': '',
        'os': 'linux',
        'privateAppIds': ['1001', '2002'],
      });

      // Re-adding unoccupied 'default' succeeds (exit Edit mode first).
      await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
      await tapAndSettle(tester, find.text('+ ${t.addAccount}'));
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
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
      final addPayload = server.operations
          .where((o) => o.$1 == 'credentialApproved')
          .last
          .$2;
      expect(addPayload.containsKey('account'), isFalse);
      expect(addPayload['label'], 'Primary');

      // RPC stale review error surfaces cleanly.
      server.revision = 'e' * 64;
      await tapAndSettle(tester, find.text('+ ${t.addAccount}'));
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
      await tapAndSettle(tester, inDialog(find.text(t.confirm)));
      expect(find.text(t.staleExtensionReview), findsOneWidget);
    },
  );

  testWidgets(
    'StoreAuthDialog handles GOG OAuth, DLsite login, itch.io dual mode, tab persistence, and HTTPS-only OAuth links',
    (tester) async {
      final server = ConsoleHarness()
        ..extraExtensions.addAll([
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
            'configured': false,
            'enabled': true,
            'kind': 'store',
          },
          {
            'id': 'store-dlsite',
            'name': 'DLsite',
            'version': '2.0.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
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
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'api.itch.io',
            'authMode': 'apiKeyOrOAuth',
            'oauthAvailable': true,
            'configured': false,
            'enabled': true,
            'kind': 'store',
          },
        ]);
      await server.pump(
        tester,
        const SingleChildScrollView(child: ConnectedStoresSection()),
      );

      // GOG OAuth open link + non-HTTPS URL guard.
      await tapAndSettle(tester, find.text(t.connect).at(0));
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-open'))),
      );
      expect(server.openedUrls.last, 'https://auth.gog.com/auth?client_id=test');
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
        'gog-code-42',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        jsonDecode(server.operations.last.$2['credential'] as String),
        {'auth': 'gog_oauth_code', 'code': 'gog-code-42'},
      );

      // DLsite requires password and keeps tab inputs across switches.
      await tapAndSettle(tester, find.text(t.connect).at(1));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'dl-user',
      );
      await tapAndSettle(tester, inDialog(find.text(t.authMethodPurchaseExport)));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-export'))),
        '[{"id":"1"}]',
      );
      await tapAndSettle(tester, inDialog(find.text(t.authMethodLogin)));
      expect(
        tester
            .widget<TextFormField>(
              inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
            )
            .controller
            ?.text,
        'dl-user',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(inDialog(find.text(t.valueRequired)), findsOneWidget);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-password'))),
        'dl-pw',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(
        jsonDecode(server.operations.last.$2['credential'] as String),
        {'auth': 'dlsite_login', 'loginId': 'dl-user', 'password': 'dl-pw'},
      );

      // itch.io surfaces 403 OAuth error, hides open button on HTTP URL, blocks empty PKCE state.
      server.rejectOAuthStatus = 403;
      await tapAndSettle(tester, find.text(t.connect).at(2));
      await tapAndSettle(tester, inDialog(find.text(t.authMethodOAuth)));
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      expect(inDialog(find.text(t.adminForbidden)), findsOneWidget);

      server
        ..rejectOAuthStatus = null
        ..rejectAuthorizeUrl = 'http://insecure.example/oauth'
        ..oauthStateOverride = '';
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-open'))),
        findsNothing,
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
        'itch-code-7',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      expect(inDialog(find.text(t.oauthStartFailed)), findsOneWidget);
    },
  );

  testWidgets(
    'JAST 2FA and magic-link flows avoid refetching until complete, transition to code, and handle expiry',
    (tester) async {
      final server = ConsoleHarness()
        ..available = false
        ..syncExtraExtensionConfigured = true
        ..jastTwoFactorState = 'st-ml-1'
        ..jastTwoFactorCodeState = 'st-code-1'
        ..jastMagicLinkPairingNumber = 34
        ..jastMagicLinkPendingPolls = 1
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
      await server.pump(
        tester,
        const SingleChildScrollView(child: ConnectedStoresSection()),
      );

      final catalogsBefore = server.extensionCatalogCalls;
      await tapAndSettle(tester, find.text(t.connect));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );

      // Magic-link dialog open, no catalog refetch yet.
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
      expect(server.extensionCatalogCalls, catalogsBefore);

      // First poll pending -> still no refetch.
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(inDialog(find.text(t.magicLinkPending)), findsOneWidget);
      expect(server.extensionCatalogCalls, catalogsBefore);

      // Second poll transitions in-place to code step.
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        findsOneWidget,
      );
      expect(inDialog(find.text(t.twoFactorAppHelp)), findsOneWidget);

      // Wrong code keeps dialog open with inline error.
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '000000',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );
      expect(inDialog(find.text(t.downloadTwoFactorInvalid)), findsOneWidget);

      // Right code completes sign-in and refreshes catalog.
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-two-factor-code'))),
        '789012',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-verify'))),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.extensionCatalogCalls, greaterThan(catalogsBefore));

      // Expired magic-link disables poll button.
      server
        ..requireJastTwoFactor = true
        ..jastTwoFactorMode = 'magic_link'
        ..jastTwoFactorState = 'st-ml-exp'
        ..jastMagicLinkPairingNumber = 42
        ..expireJastTwoFactor = true;
      await tapAndSettle(tester, find.byKey(const ValueKey('stores-edit-button')));
      await tapAndSettle(tester, find.text(t.replaceCredential));
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
        'jast@example.com',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-auth-confirm'))),
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
      );
      expect(inDialog(find.text(t.downloadTwoFactorExpired)), findsOneWidget);
      expect(
        tester
            .widget<ButtonStyleButton>(
              inDialog(find.byKey(const ValueKey('store-two-factor-poll'))),
            )
            .onPressed,
        isNull,
      );
    },
  );

  test(
    'StoreCredentialSaveResult.fromJson validates magic_link pairingNumber and default mode',
    () {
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
    },
  );
}
