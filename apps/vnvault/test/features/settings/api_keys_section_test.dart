import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/settings/api_keys_section.dart';
import 'package:vnvault/features/settings/settings_view.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/admin_error.dart';

import '../../support/admin_console_harness.dart';

void main() {
  testWidgets(
    'ApiKeysSection is strictly hidden on non-Web or non-Admin sessions',
    (tester) async {
      final nativeAdmin = ConsoleHarness(isWeb: false, isAdmin: true);
      await nativeAdmin.pump(tester, const ApiKeysSection());
      expect(find.text(t.devicesAndApiKeys), findsNothing);

      final webPlayer = ConsoleHarness(isWeb: true, isAdmin: false);
      await webPlayer.pump(tester, const ApiKeysSection());
      expect(find.text(t.devicesAndApiKeys), findsNothing);
    },
  );

  testWidgets(
    'key creation defaults to read-only, keeps host.agent exclusive, displays secret once, and only spins after confirmation',
    (tester) async {
      final server = ConsoleHarness(isWeb: true, isAdmin: true);
      await server.pump(
        tester,
        const SingleChildScrollView(child: ApiKeysSection()),
      );

      await tapAndSettle(tester, find.text(t.newKey));
      await tester.enterText(inDialog(find.byType(TextField)), 'HostBox');
      await tester.pumpAndSettle();

      // Selecting host.agent clears library.read so host.agent stays exclusive.
      await tapAndSettle(tester, inDialog(find.text(t.permHost)));
      await tapAndSettle(tester, inDialog(find.text(t.newKey)).last);
      expect(server.issuedKey?['scopes'], ['host.agent']);
      expect(find.text('one-time-key'), findsOneWidget);
      await tapAndSettle(tester, inDialog(find.text(t.close)));
      expect(find.text('one-time-key'), findsNothing);

      // Revoke is hidden in normal view and revealed only in Edit mode.
      expect(find.text(t.revoke), findsNothing);
      await tapAndSettle(tester, find.byKey(const ValueKey('api-keys-edit-button')));
      // Revoke does not spin while confirmation dialog is open.
      final pendingRevoke = server.pendingAction = Completer<void>();
      await tapAndSettle(tester, find.text(t.revoke));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(inDialog(find.text(t.revokeTitle)).last);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      pendingRevoke.complete();
      await tester.pumpAndSettle();
      expect(server.issuedKey, isNull);
      expect(find.text(t.noApiKeys), findsOneWidget);

      // Re-creating a key after revoking to empty must NOT re-arm Edit mode.
      await tapAndSettle(tester, find.text(t.newKey));
      await tester.enterText(inDialog(find.byType(TextField)), 'SecondDevice');
      await tapAndSettle(tester, inDialog(find.text(t.newKey)).last);
      await tapAndSettle(tester, inDialog(find.text(t.close)));
      expect(find.text('SecondDevice'), findsOneWidget);
      expect(find.text(t.revoke), findsNothing);
      expect(find.text(t.edit), findsOneWidget);
    },
  );

  testWidgets(
    'Web Settings shows Password card only when allowLocalFallback is true and submits correctly',
    (tester) async {
      final localServer = ConsoleHarness(
        isWeb: true,
        isAdmin: true,
        mode: 'local',
        allowLocalFallback: true,
      );
      await localServer.pump(
        tester,
        SettingsView(onDisconnect: () async {}),
        initAuth: true,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-security')));
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('settings-open-password-dialog')),
      );
      expect(inDialog(find.text(t.changePassword)), findsWidgets);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('settings-current-password'))),
        'old-password-123',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('settings-new-password'))),
        'new-password-456',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('settings-password-submit'))),
      );
      expect(localServer.lastPasswordBody, {
        'password': 'new-password-456',
        'currentPassword': 'old-password-123',
      });
      expect(find.text(t.passwordUpdated), findsOneWidget);

      final oidcServer = ConsoleHarness(
        isWeb: true,
        isAdmin: true,
        mode: 'oidc',
        user: 'oidc:reader',
        allowLocalFallback: true,
      );
      await oidcServer.pump(
        tester,
        SettingsView(onDisconnect: () async {}),
        initAuth: true,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-security')));
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('settings-open-password-dialog')),
      );
      expect(inDialog(find.text(t.setFallbackPassword)), findsWidgets);
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('settings-fallback-username'))),
        'emergency-admin',
      );
      await tester.enterText(
        inDialog(find.byKey(const ValueKey('settings-new-password'))),
        'fallback-pass-789',
      );
      await tapAndSettle(
        tester,
        inDialog(find.byKey(const ValueKey('settings-password-submit'))),
      );
      expect(oidcServer.lastPasswordBody, {
        'password': 'fallback-pass-789',
        'username': 'emergency-admin',
      });

      // Local fallback admin under mode: 'oidc' must see Change Password (current password).
      final oidcLocalUser = ConsoleHarness(
        isWeb: true,
        isAdmin: true,
        mode: 'oidc',
        user: 'local:reader',
        allowLocalFallback: true,
      );
      await oidcLocalUser.pump(
        tester,
        SettingsView(onDisconnect: () async {}),
        initAuth: true,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-security')));
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('settings-open-password-dialog')),
      );
      expect(inDialog(find.text(t.changePassword)), findsWidgets);
      expect(inDialog(find.text(t.setFallbackPassword)), findsNothing);
      expect(
        inDialog(find.byKey(const ValueKey('settings-current-password'))),
        findsOneWidget,
      );
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));

      // Non-local/non-oidc owner hides the password card.
      final externalUser = ConsoleHarness(
        isWeb: true,
        isAdmin: true,
        mode: 'oidc',
        user: 'external:reader',
        allowLocalFallback: true,
      );
      await externalUser.pump(
        tester,
        SettingsView(onDisconnect: () async {}),
        initAuth: true,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-security')));
      expect(find.byKey(const ValueKey('settings-open-password-dialog')), findsNothing);
      expect(find.text(t.changePassword), findsNothing);
      expect(find.text(t.setFallbackPassword), findsNothing);
    },
  );

  testWidgets(
    'AuthController surfaces AdminStatusError so ApiKeysSection shows localized 401/403 messages',
    (tester) async {
      final expired = ConsoleHarness(isWeb: true, isAdmin: true)
        ..apiKeysStatus = 401;
      await expired.pump(tester, const ApiKeysSection());
      expect(find.text(t.adminExpired), findsOneWidget);

      final forbidden = ConsoleHarness(isWeb: true, isAdmin: true)
        ..apiKeysStatus = 403;
      await forbidden.pump(tester, const ApiKeysSection());
      expect(find.text(t.adminForbidden), findsOneWidget);

      final auth = AuthController(
        webOverride: true,
        baseUriOverride: consoleOrigin,
        httpClient: MockClient((_) async => http.Response('', 403)),
      );
      addTearDown(auth.dispose);
      await expectLater(auth.listApiKeys(), throwsA(isA<AdminStatusError>()));
      await expectLater(
        auth.createApiKey(name: 'k', scopes: const ['library.read']),
        throwsA(isA<AdminStatusError>()),
      );
      await expectLater(
        auth.revokeApiKey('id'),
        throwsA(isA<AdminStatusError>()),
      );
      await expectLater(
        auth.authorizeDevice(userCode: 'ABCD', approve: true),
        throwsA(isA<AdminStatusError>()),
      );
      await expectLater(
        auth.createHandoffPairing(
          deviceName: 'Deck',
          codeChallenge: 'challenge',
        ),
        throwsA(isA<AdminStatusError>()),
      );
    },
  );
}
