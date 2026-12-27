import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/features/auth/auth_controller.dart';

import '../support/admin_harness.dart';

void main() {
  testWidgets('local setup validates credentials, then opens the overview', (
    tester,
  ) async {
    final server = Harness(signedIn: false, setup: true);
    await server.open(tester);
    await tester.enterText(find.byType(TextField).first, 'reader');
    await tester.enterText(find.byType(TextField).last, 'short');
    await tap(tester, find.text('Create administrator'));
    expect(server.requests, hasLength(1));
    await tester.enterText(find.byType(TextField).last, 'long-passphrase');
    await tap(tester, find.text('Create administrator'));
    expect(find.text('Scan folders'), findsOneWidget);
    expect(server.requests.map((r) => r.url.path), contains('/auth/setup'));
    for (final req in server.requests) {
      expect(req.url.origin, origin.origin);
      expect(req.url.query, isEmpty);
      expect(req.followRedirects, isFalse);
      if (req.method == 'POST') {
        expect(req.headers['content-type'], startsWith('application/json'));
      }
    }
  });

  testWidgets('non-admin accounts cannot open the console', (tester) async {
    final server = Harness(isAdmin: false);
    await server.open(tester);
    expect(
      find.textContaining('does not have administrator access'),
      findsOneWidget,
    );
    expect(server.requests, hasLength(1));
  });

  testWidgets('OIDC auto-login uses the current origin', (tester) async {
    final server = Harness(mode: 'oidc', signedIn: false);
    await server.open(tester, width: 390);
    expect(server.redirects, [origin.resolve('/auth/oidc/login')]);
  });

  test('logout keeps adminClient alive when returning an external redirect', () async {
    final server = Harness(mode: 'oidc')
      ..logoutRedirect = 'https://sso.example/logout';
    final container = ProviderContainer(
      overrides: [adminClientProvider.overrideWithValue(server.api)],
    );
    addTearDown(container.dispose);
    addTearDown(server.api.close);

    final statusCallsBefore = server.requests
        .where((r) => r.url.path == '/auth/status')
        .length;
    await container.read(identityProvider.future);
    expect(
      server.requests.where((r) => r.url.path == '/auth/status').length,
      statusCallsBefore + 1,
    );

    final next = await container.read(authControllerProvider.notifier).logout();
    expect(next, Uri.parse('https://sso.example/logout'));
    await Future<void>.delayed(Duration.zero);
    // Still only one /auth/status fetch because adminClientProvider was not invalidated.
    expect(
      server.requests.where((r) => r.url.path == '/auth/status').length,
      statusCallsBefore + 1,
    );
  });
}
