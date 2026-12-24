import 'dart:async';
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
  bool includeStore = false;
  bool catalogOnly = false;
  String snapshot = 'snapshot';
  final downloads = <Json>[];
  String? reject;
  Completer<void>? pending;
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
        if (params['action'] == 'download') {
          final product = jsonDecode(params['payload'] as String) as Json;
          downloads.add(product);
          await pending?.future;
          if (product['productId'] == reject) return http.Response('', 403);
          return rpc({'message': 'Verified'});
        }
        return rpc({
          'storage': {'bytes': 1048576, 'freeBytes': 524288},
          'jobs': [
            {'label': 'Scan folders', 'state': 'complete'},
          ],
        });
      case '/api/rpc/extension/configure':
        enabled = params['action'] == 'enable';
        return rpc({});
      case '/api/rpc/extension/invoke':
        final input = jsonDecode(params['input'] as String) as Json;
        final first = input['page'] == 1;
        return rpc({
          'items': [
            for (final n in first ? [1, 2, 3] : [4])
              {'id': 'product-$n', 'title': 'Game $n'},
          ],
          'more': first,
          'syncedAt': '2026-01-01T00:00:00Z',
          'snapshot': snapshot,
        });
      case '/api/rpc/extension/catalog':
        return rpc({
          'repositories': ['bundled'],
          'extensions': [
            if (includeStore)
              {
                'id': 'store-test',
                'name': 'Example store',
                'version': '1.0.0',
                'repository': 'bundled',
                if (catalogOnly) 'authHost': 'example.org',
                'configured': true,
                'enabled': true,
                'kind': 'store',
              },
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

Future<Harness> purchases(
  WidgetTester tester, {
  double width = 1280,
  bool catalogOnly = false,
}) async {
  final server = Harness()
    ..includeStore = true
    ..catalogOnly = catalogOnly;
  await server.open(tester, width: width);
  if (find.byType(DrawerButton).evaluate().isNotEmpty) {
    await tap(tester, find.byType(DrawerButton));
    await tap(
      tester,
      find.descendant(of: find.byType(Drawer), matching: find.text('Stores')),
    );
  } else {
    await tap(tester, find.widgetWithText(ListTile, 'Stores'));
  }
  await tap(tester, find.text('Browse'));
  if (!catalogOnly) await tap(tester, find.text('Mirror purchases'));
  return server;
}

Finder inDialog(Finder target) =>
    find.descendant(of: find.byType(AlertDialog), matching: target);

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
