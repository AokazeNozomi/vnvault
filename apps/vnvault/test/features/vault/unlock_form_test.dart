import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/vault/unlock_view.dart';
import 'package:vnvault/i18n/strings.g.dart';

void main() {
  testWidgets(
    'UnlockForm disables Connect and ignores resubmit while standard SSO polling is active',
    (tester) async {
      var startCalls = 0;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: UnlockForm(
              configured: () async => false,
              openBrowser: (_) async => true,
              authFactory: (store) => AuthController(
                tokenStore: store,
                webOverride: false,
                httpClient: MockClient((req) async {
                  if (req.url.path == '/auth/device/start') {
                    startCalls++;
                    return http.Response(
                      jsonEncode({
                        'deviceCode': 'dev-$startCalls',
                        'userCode': 'ABCD-2345',
                        'verificationUri': 'https://vault.example.org/?pair=1',
                        'expiresIn': 300,
                        'interval': 60,
                      }),
                      200,
                    );
                  }
                  if (req.url.path == '/auth/device/poll') {
                    return http.Response(
                      jsonEncode({'status': 'pending'}),
                      202,
                    );
                  }
                  return http.Response('', 404);
                }),
              ),
              onUnlock: (_, _, _, _) async {},
              onCancel: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'https://vault.example.org',
      );
      await tester.tap(find.text(t.signInWithBrowser));
      await tester.pumpAndSettle();

      final passField = find.byType(TextField).last;
      await tester.enterText(passField, 'vault-passphrase-123');
      await tester.tap(find.widgetWithText(FilledButton, t.signInWithBrowser));
      await tester.pumpAndSettle();

      expect(startCalls, 1);
      expect(find.text('ABCD-2345'), findsOneWidget);

      final connectButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, t.connect),
      );
      expect(connectButton.onPressed, isNull);

      // Pressing Enter in the passphrase field must not restart pairing.
      await tester.showKeyboard(passField);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(startCalls, 1);
    },
  );

  testWidgets('UnlockForm autofocuses handoff code field on proxy redirect', (
    tester,
  ) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: UnlockForm(
            configured: () async => false,
            openBrowser: (_) async => true,
            authFactory: (store) => AuthController(
              tokenStore: store,
              webOverride: false,
              httpClient: MockClient((req) async {
                if (req.url.path == '/auth/device/start') {
                  return http.Response(
                    '',
                    302,
                    headers: {'location': 'https://sso.example'},
                  );
                }
                return http.Response('', 404);
              }),
            ),
            onUnlock: (_, _, _, _) async {},
            onCancel: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://vault.example.org',
    );
    await tester.tap(find.text(t.signInWithBrowser));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'vault-passphrase-123');
    await tester.tap(find.widgetWithText(FilledButton, t.signInWithBrowser));
    await tester.pumpAndSettle();

    final handoffField = tester.widget<TextField>(
      find.widgetWithText(TextField, t.pairingUserCodeLabel),
    );
    expect(handoffField.autofocus, isTrue);
  });
}
