import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/app/admin_app.dart';
import 'package:vnvault_admin/core/admin.dart';
import 'package:vnvault_admin/features/console/console_controller.dart';
import 'package:vnvault_admin/features/console/library.dart';

final origin = Uri.parse('https://console.example');

class Harness {
  Harness({
    this.signedIn = true,
    this.isAdmin = true,
    this.mode = 'local',
    this.setup = false,
  });
  bool signedIn;
  bool isAdmin;
  bool setup;
  String mode;
  final requests = <http.Request>[];
  final redirects = <Uri>[];
  Json? issued;
  bool enabled = true;
  bool expired = false;
  late final api = Admin(
    origin,
    httpClient: MockClient(handle),
    onExpired: () => expired = true,
  );

  Future<http.Response> handle(http.Request req) async {
    requests.add(req);
    final params = req.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(req.body) as Json;
    http.Response response(Object data) => http.Response(
      jsonEncode(data),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    http.Response rpc(Json data) => response(jsonEncode(data));
    switch (req.url.path) {
      case '/auth/status':
        return response({
          'mode': mode,
          'admin': isAdmin,
          'authenticated': signedIn,
          'setupRequired': setup,
          'autoLogin': mode == 'oidc',
          'user': signedIn ? 'reader' : null,
        });
      case '/auth/setup':
      case '/auth/login':
        signedIn = true;
        setup = false;
        return response({'ok': true});
      case '/auth/api-keys':
        if (!signedIn) return http.Response('', 401);
        if (req.method == 'POST') {
          issued = {...params, 'id': 'one'};
          return response({'id': 'one', 'token': 'one-time-key'});
        }
        return response({
          'keys': [?issued],
        });
      case '/auth/api-keys/revoke':
        issued = null;
        return response({'ok': true});
      case '/api/rpc/admin/execute':
        return rpc({
          'storage': {'bytes': 1048576, 'freeBytes': 524288},
          'jobs': [
            {'label': 'Scan folders', 'state': 'complete'},
          ],
        });
      case '/api/rpc/extension/configure':
        enabled = params['action'] == 'enable';
        return rpc({});
      case '/api/rpc/extension/catalog':
        return rpc({
          'repositories': ['bundled'],
          'extensions': [
            {
              'id': 'metadata-vndb',
              'name': 'VNDB',
              'version': '1.0.0',
              'enabled': enabled,
              'kind': 'metadata',
            },
          ],
        });
      case '/api/rpc/library/list':
        return response([]);
      default:
        return http.Response('', 404);
    }
  }

  Future<void> open(WidgetTester tester, {double width = 1280}) async {
    tester.view.physicalSize = Size(width, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(api.close);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [backendProvider.overrideWithValue(api)],
        child: AdminApp(navigate: redirects.add),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('Playnite import validates each mapping and strips extra fields', () {
    expect(
      parseMatches('[{"folder":"JP/Title","vndbId":"v42","private":true}]'),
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
      expect(() => parseMatches(invalid), throwsFormatException);
    }
  });

  test('a rejected session signals expiry and rejects the request', () async {
    final server = Harness(signedIn: false);
    addTearDown(server.api.close);
    await expectLater(server.api.keys(), throwsA(isA<AdminError>()));
    expect(server.expired, isTrue);
  });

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
    await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('the compact layout has a working library drawer', (
    tester,
  ) async {
    final server = Harness();
    await server.open(tester, width: 390);
    await tap(tester, find.byType(DrawerButton));
    await tap(
      tester,
      find.descendant(of: find.byType(Drawer), matching: find.text('Library')),
    );
    expect(find.textContaining('No games indexed'), findsOneWidget);
    expect(jsonDecode(server.requests.last.body), {'offset': 0});
  });

  testWidgets('extension state refreshes after a change', (tester) async {
    final server = Harness();
    await server.open(tester);
    await tap(tester, find.text('Extensions'));
    await tap(tester, find.text('Disable'));
    expect(server.enabled, isFalse);
    expect(find.text('Enable'), findsOneWidget);
  });

  testWidgets(
    'key creation defaults to read-only and displays the secret once',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.text('API keys'));
      await tap(tester, find.text('Create key'));
      await tester.enterText(find.byType(TextField), 'Tablet');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Create key').last);
      expect(server.issued?['scopes'], ['library.read']);
      expect(find.text('one-time-key'), findsOneWidget);
      await tap(tester, find.text('Close'));
      expect(find.text('one-time-key'), findsNothing);
      // The revoke button stays busy until the confirmation completes.
      await tester.tap(find.text('Revoke'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tap(tester, find.text('Revoke key').last);
      expect(server.issued, isNull);
      expect(find.text('No API keys issued.'), findsOneWidget);
    },
  );
}
