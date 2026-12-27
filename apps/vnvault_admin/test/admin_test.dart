import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/app/admin_app.dart';
import 'package:vnvault_admin/app/admin_client.dart';
import 'package:vnvault_admin/app/ui/admin_dialogs.dart';
import 'package:vnvault_admin/core/admin_models.dart';
import 'package:vnvault_admin/core/translations.g.dart';
import 'package:vnvault_admin/features/auth/auth_controller.dart';
import 'package:vnvault_admin/features/library/library_controller.dart';
import 'package:vnvault_admin/features/overview/overview_controller.dart';
import 'package:vnvault_admin/features/storage/storage_controller.dart';
import 'package:vnvault_admin/features/stores/stores_controller.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'support/cover_test_helpers.dart';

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
  bool installed = true;
  bool expired = false;
  bool includeStore = false;
  bool externalStore = false;
  bool bundledSteam = false;
  bool? steamDepotAvailable;
  List<Map<String, Object?>>? storeAccounts;
  bool catalogOnly = false;
  bool linkedPurchases = false;
  bool available = true;
  bool includeSessions = false;
  String generation = 'generation-1';
  bool includeTitle = false;
  bool includeSource = false;
  bool covers = false;
  String approval = 'a' * 64;
  String revision = 'd' * 64;
  bool includeMetadataExport = false;
  bool matchingRecord = true;
  bool damaged = false;
  bool rejectQueue = false;
  bool rejectPatches = false;
  final extraExtensions = <Json>[];
  final jobs = <Json>[];
  final operations = <(String, Json)>[];
  final staged = <Json>[];
  String snapshot = 'snapshot';
  final downloads = <Json>[];
  String? reject;
  bool rejectAsSessionRequired = false;
  Completer<void>? pending;
  Completer<void>? pendingAction;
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
        await pendingAction?.future;
        issued = null;
        return response({'ok': true});
      case '/api/rpc/admin/execute':
        final action = params['action'] as String;
        final payload = jsonDecode(params['payload'] as String) as Json;
        operations.add((action, payload));
        if (action == 'previewCover') {
          return rpc({
            'game': payload['game'],
            'index': payload['index'],
            'count': 2,
            'digest': 'selection-${payload['index']}',
            'standardOnly': true,
            'bytes': oneByOnePngBase64,
          });
        }
        if (action == 'startStoreOAuth') {
          final id = payload['id'] as String;
          return rpc({
            'authorizeUrl': id == 'store-gog'
                ? 'https://auth.gog.com/auth?client_id=test'
                : 'https://itch.io/user/oauth?client_id=test',
            'redirectUri': id == 'store-gog'
                ? 'https://embed.gog.com/on_login_success?origin=client'
                : 'urn:ietf:wg:oauth:2.0:oob',
            'mode': id == 'store-gog' ? 'oauth_code' : 'oauth_pkce',
            if (id == 'store-itch') 'state': 'pkce-state-1',
          });
        }
        if (action == 'saveCover') return rpc({'saved': true});
        if (action == 'configureApproved') {
          if (payload['expectedApproval'] != approval ||
              payload['expectedRevision'] != revision) {
            return http.Response('stale_extension_review', 400);
          }
          if (payload['action'] == 'remove') {
            installed = false;
          } else {
            enabled = payload['action'] == 'enable';
          }
          return rpc({});
        }
        if (action == 'credentialApproved') {
          if (payload['expectedApproval'] != approval ||
              payload['expectedRevision'] != revision) {
            return http.Response('stale_extension_review', 400);
          }
          available = payload['credential'] != '';
          return rpc({});
        }
        if (action == 'installApproved') {
          if (!payload.containsKey('expectedRevision') ||
              payload['expectedRevision'] !=
                  (includeSource ? revision : null)) {
            return http.Response('stale_extension_review', 400);
          }
          includeSource = true;
          return rpc({});
        }
        if (action == 'queueDownloads') {
          if (rejectQueue) return http.Response('', 503);
          final ids = (payload['productIds'] as List).cast<String>();
          for (final id in ids) {
            jobs.add({
              'id': 'job-$id',
              'label': 'Purchase $id',
              'state': 'queued',
              'canCancel': true,
            });
          }
          return rpc({'count': ids.length});
        }
        if (action == 'cancelDownload' || action == 'retryDownload') {
          final job = jobs.singleWhere((row) => row['id'] == payload['id']);
          final cancel = action == 'cancelDownload';
          job['canCancel'] = !cancel;
          job['canRetry'] = cancel;
          job['state'] = cancel ? 'cancelled' : 'queued';
          return rpc({});
        }
        if (action == 'inbox') {
          return rpc({
            'configured': true,
            'items': staged,
            'stagedBytes': 512,
            'freeBytes': 1048576,
            'count': staged.length,
          });
        }
        if (action == 'verifyStaged' || action == 'removeStaged') {
          if (action == 'removeStaged') staged.clear();
          return rpc({'ok': !damaged});
        }
        if (action == 'promoteStaged') {
          return rpc({
            'ok': true,
            'destination': payload['destinationKind'] == 'patch'
                ? 'Patches/Series/One/${payload['targetName']}'
                : 'managed/${payload['targetName']}',
            'files': 2,
          });
        }
        if (action == 'stop' || action == 'detach') {
          if (payload['generation'] != generation) {
            return http.Response('', 409);
          }
          if (action == 'stop') includeSessions = false;
        }
        if (action == 'patches') {
          if (rejectPatches) return http.Response('', 403);
          return rpc({
            'patches': ['Example overlay'],
          });
        }
        if (action == 'compose') return rpc({'message': 'Verified 5 files'});
        if (action == 'rescan') includeTitle = true;
        if (action == 'override') title = payload['title'] as String;
        if (action == 'match') matchedId = payload['vndbId'] as String;
        if (params['action'] == 'download') {
          final product = jsonDecode(params['payload'] as String) as Json;
          downloads.add(product);
          await pending?.future;
          if (product['productId'] == reject) {
            if (rejectAsSessionRequired) {
              return http.Response('steam_session_required', 400);
            }
            return http.Response('', 403);
          }
          return rpc({'message': 'Verified'});
        }
        return rpc({
          'storage': {'bytes': 1048576, 'freeBytes': 524288},
          'jobs': [
            {'label': 'Scan folders', 'state': 'complete'},
            ...jobs,
          ],
          if (includeSessions)
            'sessions': [
              {
                'id': 'host-1',
                'title': 'Session 1',
                'state': 'attached',
                'generation': generation,
              },
            ],
        });
      case '/api/rpc/extension/invoke':
        final input = jsonDecode(params['input'] as String) as Json;
        if (params['operation'] == 'search') {
          return rpc({
            'items': [
              {
                'id': includeMetadataExport || covers ? '123' : 'v17',
                'title': 'Example record',
              },
            ],
            'more': false,
          });
        }
        if (params['operation'] == 'details') {
          return rpc({
            'id': matchingRecord ? input['id'] : 'v99',
            'title': 'Example record',
            if (covers) 'artwork': <Json>[{}, {}],
            'developers': [
              {'name': 'Example studio'},
            ],
          });
        }
        if (params['operation'] == 'uploads') {
          return rpc({
            'items': [
              {'id': '42', 'title': 'Demo.zip', 'size': 512},
            ],
          });
        }
        final first = input['page'] == 1;
        return rpc({
          'items': [
            for (final n in first ? [1, 2, 3] : [4])
              {
                'id': 'product-$n',
                'title': 'Game $n',
                if (linkedPurchases) 'canDownload': n == 2,
              },
          ],
          'more': first,
          'syncedAt': '2026-01-01T00:00:00Z',
          'snapshot': snapshot,
        });
      case '/api/rpc/extension/catalog':
        return rpc({
          'repositories': ['bundled'],
          'extensions': [
            ...extraExtensions,
            if (includeMetadataExport)
              {
                'name': 'ErogameScape',
                'id': 'metadata-erogamescape',
                'repository': 'bundled',
                'approval': approval,
                'revision': revision,
                'version': '1.0.0',
                'kind': 'metadata',
                'configured': available,
                'enabled': true,
              },
            if (includeSource)
              {
                'name': 'New source',
                'id': 'metadata-new',
                'version': '1.0.0',
                'sha256': 'b' * 64,
                'approval': 'a' * 64,
                'revision': revision,
                'repository': 'bundled',
                'kind': 'metadata',
                'enabled': true,
              },
            if (includeStore)
              {
                'id': (externalStore || bundledSteam)
                    ? 'store-steam'
                    : 'store-test',
                'name': bundledSteam ? 'Steam' : 'Example store',
                'version': bundledSteam ? '1.3.0' : '1.0.0',
                'repository': externalStore
                    ? 'https://third.example/index.json'
                    : 'bundled',
                'approval': approval,
                'revision': revision,
                if (catalogOnly || linkedPurchases || bundledSteam)
                  'authHost': bundledSteam
                      ? 'api.steampowered.com'
                      : 'example.org',
                if (linkedPurchases) 'canMirror': true,
                if (linkedPurchases) 'canListUploads': true,
                if (steamDepotAvailable != null)
                  'steamDepotAvailable': steamDepotAvailable,
                if (storeAccounts != null) 'accounts': storeAccounts,
                if (bundledSteam && !linkedPurchases) 'canMirror': false,
                'configured': available,
                'enabled': true,
                'kind': 'store',
              },
            if (installed)
              {
                'id': 'metadata-vndb',
                'name': 'VNDB',
                'version': '1.0.0',
                'approval': approval,
                'repository': 'https://catalog.example/index.json',
                'revision': revision,
                'enabled': enabled,
                'kind': 'metadata',
              },
          ],
        });
      case '/api/rpc/extension/repository':
        return rpc({
          'extensions': [
            {
              'name': 'New source',
              'id': 'metadata-new',
              'version': '1.0.0',
              'sha256': 'b' * 64,
              'approval': approval,
              'authHost': 'example.org',
              'hosts': ['example.org'],
            },
          ],
        });
      case '/api/rpc/library/list':
        return response([
          if (includeTitle)
            {
              'id': 5,
              'title': title,
              'executable': 'game.exe',
              'folder': 'English/Example',
              'vndbId': matchedId,
            },
        ]);
      case '/api/rpc/library/details':
        return rpc({
          'metadata': {'title': title, 'id': matchedId},
        });
      default:
        return http.Response('', 404);
    }
  }

  String title = 'Original game';
  String? matchedId;

  Future<void> open(WidgetTester tester, {double width = 1280}) async {
    tester.view.physicalSize = Size(width, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(api.close);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [adminClientProvider.overrideWithValue(api)],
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

Future<void> openDialog(WidgetTester tester, Finder target) async {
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
  test(
    'errorReason maps AdminError and real RPC HTTP error statuses',
    () async {
      expect(errorReason(const AdminError(401)), t.common.expired);
      expect(errorReason(const AdminError(403)), t.common.forbidden);
      expect(errorReason(const AdminError(429)), t.common.tooManyRequests);
      expect(errorReason(const AdminError(503)), t.common.unavailable);
      expect(errorReason(const AdminError(400)), t.common.badRequest);
      expect(
        errorReason(ServerpodClientBadRequest('stale_extension_review')),
        t.common.staleExtensionReview,
      );
      expect(
        errorReason(ServerpodClientBadRequest('other')),
        t.common.badRequest,
      );

      for (final (code, expected) in [
        (401, t.common.expired),
        (403, t.common.forbidden),
        (429, t.common.tooManyRequests),
        (503, t.common.unavailable),
        (400, t.common.badRequest),
      ]) {
        final api = Admin(
          origin,
          onExpired: () {},
          httpClient: MockClient((_) async => http.Response('err', code)),
        );
        addTearDown(api.close);
        Object? caught;
        try {
          await api.execute(Operation.overview);
        } on Object catch (error) {
          caught = error;
        }
        expect(caught, isA<ServerpodClientHttpException>());
        expect(errorReason(caught!), expected);
      }
    },
  );

  test('Admin.close works cleanly before any RPC call', () {
    final server = Harness();
    expect(server.api.close, returnsNormally);
    expect(server.requests, isEmpty);
  });

  test(
    'download and promoteStaged invalidate the matching providers',
    () async {
      final server = Harness()..includeTitle = true;
      var overviewLoads = 0;
      var inboxLoads = 0;
      var gamesLoads = 0;
      final container = ProviderContainer(
        overrides: [
          adminClientProvider.overrideWithValue(server.api),
          overviewProvider.overrideWith((ref) async {
            overviewLoads++;
            return const AdminOverview(
              storage: StorageInfo(),
              hosts: [],
              sessions: [],
              jobs: [],
              storeCount: 0,
            );
          }),
          inboxProvider(1).overrideWith((ref) async {
            inboxLoads++;
            return const StoreInbox(
              configured: true,
              items: [],
              count: '0',
              more: false,
            );
          }),
          gamesProvider(0).overrideWith((ref) async {
            gamesLoads++;
            return const [];
          }),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(server.api.close);

      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (1, 1, 1));

      await container
          .read(storesControllerProvider.notifier)
          .download(
            storeId: 'store-test',
            productId: 'product-1',
            snapshot: 'snapshot',
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (2, 2, 1));

      const file = StagedFile(
        id: 'abc',
        sha256:
            'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
        stamp: 'stamp',
        modified: '2026-01-01T00:00:00Z',
      );
      await container
          .read(storageControllerProvider.notifier)
          .promoteStaged(
            const PromotionRequest(
              file: file,
              patch: true,
              targetName: 'PatchOne',
              entryId: 5,
            ),
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (3, 3, 1));

      await container
          .read(storageControllerProvider.notifier)
          .promoteStaged(
            const PromotionRequest(
              file: file,
              patch: false,
              targetName: 'GameOne',
            ),
          );
      await container.read(overviewProvider.future);
      await container.read(inboxProvider(1).future);
      await container.read(gamesProvider(0).future);
      expect((overviewLoads, inboxLoads, gamesLoads), (4, 4, 2));
    },
  );

  testWidgets('reviewed cover requires both ratings on the exact preview', (
    tester,
  ) async {
    final server = Harness()
      ..includeTitle = true
      ..covers = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Manage'));
    await openDialog(tester, find.text('Choose SteamGridDB cover'));
    await openDialog(tester, find.byTooltip('Search'));
    await openDialog(tester, find.byTooltip('Details'));
    await tester.ensureVisible(find.text('Review cover'));
    await tester.tap(find.text('Review cover'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await waitForPreview(tester);
    final save = find.widgetWithText(FilledButton, 'Save cover');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).first);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).last);
    await tester.tap(find.byIcon(Icons.chevron_right).last);
    await tester.pump();
    await waitForPreview(tester);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await openDialog(tester, find.byType(ChoiceChip).first);
    await openDialog(tester, find.byType(ChoiceChip).last);
    await tap(tester, save);
    expect(server.operations.where((o) => o.$1 == 'saveCover').single.$2, {
      'id': 5,
      'game': '123',
      'index': 1,
      'version': null,
      'digest': 'selection-1',
      'sexual': 0,
      'violence': 2,
    });
    expect(find.text('Cover updated.'), findsOneWidget);
  });

  testWidgets('errors inside TitleDetailsDialog render visibly in the dialog', (
    tester,
  ) async {
    final server = Harness()
      ..includeTitle = true
      ..rejectPatches = true;
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Manage'));
    await tap(tester, inDialog(find.text('Patches')));
    expect(
      inDialog(
        find.text('This account or browser origin does not have access.'),
      ),
      findsOneWidget,
    );
  });

  test('Playnite import validates each mapping and strips extra fields', () {
    expect(
      parsePlayniteMatches(
        '[{"folder":"JP/Title","vndbId":"v42","private":true}]',
      ),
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
      expect(() => parsePlayniteMatches(invalid), throwsFormatException);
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
    await tap(tester, find.text('Enable'));
    expect(server.enabled, isTrue);
    expect(
      server.operations
          .where((op) => op.$1 == 'configureApproved')
          .map((op) => op.$2),
      [
        for (final action in ['disable', 'enable'])
          {
            'id': 'metadata-vndb',
            'action': action,
            'expectedApproval': server.approval,
            'expectedRevision': server.revision,
          },
      ],
    );
  });

  testWidgets(
    'a stale removal confirmation preserves a replaced installation',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.text('Extensions'));
      await openDialog(tester, find.text('Remove'));
      expect(
        find.textContaining('https://catalog.example/index.json'),
        findsOneWidget,
      );
      // A reinstall or a credential change can preserve the exact manifest.
      server.revision = 'e' * 64;
      await tap(tester, inDialog(find.text('Remove extension')).last);
      expect(server.installed, isTrue);
      expect(
        find.textContaining('Review the current installation'),
        findsOneWidget,
      );
      expect(
        server.operations.where((op) => op.$1 == 'configureApproved').single.$2,
        {
          'id': 'metadata-vndb',
          'action': 'remove',
          'expectedApproval': 'a' * 64,
          'expectedRevision': 'd' * 64,
        },
      );
      await openDialog(tester, find.text('Remove'));
      await tap(tester, inDialog(find.text('Remove extension')).last);
      expect(server.installed, isFalse);
      expect(find.text('Remove'), findsNothing);
      expect(
        server.operations
            .where((op) => op.$1 == 'configureApproved')
            .last
            .$2['expectedRevision'],
        server.revision,
      );
    },
  );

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

  testWidgets(
    'storage verification, removal and inboxHelp refer to the reviewed stamp',
    (tester) async {
      final server = Harness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Storage'));
      expect(
        find.textContaining('leaves the staged archive in the inbox'),
        findsOneWidget,
      );
      await tap(tester, find.text('Verify checksum'));
      expect(server.operations.last.$2, item);
      expect(
        find.textContaining('matches its original SHA-256'),
        findsOneWidget,
      );
      server.damaged = true;
      await tap(tester, find.text('Verify checksum'));
      expect(find.textContaining('The checksum changed.'), findsOneWidget);
      server.damaged = false;
      await openDialog(tester, find.text('Delete staged file'));
      await tap(tester, inDialog(find.text('Cancel')));
      expect(server.staged, hasLength(1));
      await openDialog(tester, find.text('Delete staged file'));
      await tap(tester, inDialog(find.text('Delete staged file')).last);
      expect(
        server.operations.where((op) => op.$1 == 'removeStaged').single.$2,
        item,
      );
      expect(server.staged, isEmpty);
      expect(find.textContaining('no staged downloads'), findsOneWidget);
    },
  );

  testWidgets(
    'storage promote dialogs validate inputs and submit promoteStaged',
    (tester) async {
      final server = Harness();
      final item = {'id': 'abc', 'sha256': 'f' * 64, 'stamp': 'stamp'};
      server.staged.add({
        ...item,
        'bytes': 512,
        'modified': '2026-01-01T00:00:00Z',
      });
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Storage'));

      await openDialog(tester, find.text('Promote to library'));
      await tester.enterText(inDialog(find.byType(TextFormField)), '../escape');
      await openDialog(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote to library')),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged'), isEmpty);

      await tester.enterText(inDialog(find.byType(TextFormField)), 'MyGame');
      await tap(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote to library')),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged').single.$2,
        {...item, 'destinationKind': 'game', 'targetName': 'MyGame'},
      );
      expect(
        find.text('Staged file promoted into the library.'),
        findsOneWidget,
      );

      await openDialog(tester, find.text('Promote as patch'));
      final fields = inDialog(find.byType(TextFormField));
      await tester.enterText(fields.at(0), '0');
      await tester.enterText(fields.at(1), 'EnglishPatch');
      await openDialog(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote as patch')),
      );
      expect(
        server.operations.where((o) => o.$1 == 'promoteStaged'),
        hasLength(1),
      );

      await tester.enterText(fields.at(0), '42');
      await tap(
        tester,
        inDialog(find.widgetWithText(FilledButton, 'Promote as patch')),
      );
      expect(server.operations.where((o) => o.$1 == 'promoteStaged').last.$2, {
        ...item,
        'destinationKind': 'patch',
        'entryId': 42,
        'targetName': 'EnglishPatch',
      });
    },
  );

  testWidgets(
    'VNDB search requires review and rejects a mismatched result ID',
    (tester) async {
      final server = Harness()
        ..includeTitle = true
        ..matchingRecord = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Library'));
      await tap(tester, find.text('Manage'));
      await openDialog(tester, find.text('Search VNDB'));
      await openDialog(tester, find.byTooltip('Search'));
      await openDialog(tester, find.byTooltip('Details'));
      expect(find.textContaining('no matching record'), findsOneWidget);
      expect(find.text('Use this match'), findsNothing);
      server.matchingRecord = true;
      await openDialog(tester, find.byTooltip('Details'));
      expect(server.matchedId, isNull);
      expect(find.text('Example studio'), findsOneWidget);
      await tap(tester, find.text('Use this match'));
      expect(server.matchedId, 'v17');
      expect(find.text('VNDB ID · v17'), findsOneWidget);
      await tap(tester, find.text('Close'));
    },
  );

  testWidgets(
    'metadata export stays obscured and lookup never changes a match',
    (tester) async {
      final server = Harness()
        ..includeMetadataExport = true
        ..available = false;
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));
      await openDialog(tester, find.text('Import metadata'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await tester.enterText(
        find.byType(TextField),
        '[{"id":123,"gamename":"Example"}]',
      );
      await tap(tester, find.text('Confirm'));
      expect(find.text('Replace metadata'), findsOneWidget);
      await tap(tester, find.text('Look up'));
      await tester.enterText(find.byType(TextField), 'Example');
      await tester.pump();
      await tap(tester, find.byTooltip('Search'));
      await tap(tester, find.byTooltip('Details'));
      expect(find.text('Example studio'), findsOneWidget);
      expect(find.text('Use this match'), findsNothing);
      await tap(tester, find.text('Close'));
      expect(server.matchedId, isNull);
    },
  );

  testWidgets('library mutations reload matches, titles and patch results', (
    tester,
  ) async {
    final server = Harness();
    await server.open(tester);
    await tap(tester, find.widgetWithText(ListTile, 'Library'));
    await tap(tester, find.text('Scan library'));
    await tap(tester, find.text('Manage'));
    await openDialog(tester, find.text('Match VNDB'));
    await tester.enterText(inDialog(find.byType(TextField)), 'v17');
    await tap(tester, find.text('Confirm'));
    expect(find.text('VNDB ID · v17'), findsOneWidget);
    await openDialog(tester, find.text('Edit title'));
    await tester.enterText(inDialog(find.byType(TextField)), 'Revised game');
    await tap(tester, find.text('Confirm'));
    await tap(tester, find.text('Patches'));
    await openDialog(tester, find.text('Compose'));
    await tap(tester, inDialog(find.text('Compose build')).last);
    expect(find.text('Verified 5 files'), findsOneWidget);
    await tap(tester, find.text('Close'));
    expect(find.text('Revised game'), findsOneWidget);
    expect(server.operations.where((op) => op.$1 == 'compose').single.$2, {
      'id': 5,
      'patch': 'Example overlay',
    });
  });

  testWidgets(
    'installation asks for approval of an operator-configured source',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.widgetWithText(ListTile, 'Extensions'));
      await tap(tester, find.text('bundled'));
      await openDialog(tester, find.text('Install'));
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      expect(server.includeSource, isFalse);
      await tap(tester, inDialog(find.text('Install extension')).last);
      expect(
        server.operations.where((op) => op.$1 == 'installApproved').single.$2,
        {
          'id': 'metadata-new',
          'url': 'bundled',
          'expectedDigest': 'b' * 64,
          'expectedApproval': 'a' * 64,
          'expectedRevision': null,
        },
      );
      expect(server.includeSource, isTrue);
      expect(find.text('Installed'), findsOneWidget);
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.text('Installed'), findsOneWidget);
      // A new permission set requires approval even at the same version.
      server.approval = 'c' * 64;
      await tap(tester, find.byTooltip('Refresh'));
      expect(find.text('Update'), findsOneWidget);
      await openDialog(tester, find.text('Update'));
      server.revision = 'e' * 64;
      await tap(tester, inDialog(find.text('Update extension')).last);
      expect(
        server.operations
            .where((op) => op.$1 == 'installApproved')
            .last
            .$2['expectedRevision'],
        'd' * 64,
      );
      expect(find.text('Update'), findsOneWidget);
    },
  );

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

  testWidgets(
    'key creation defaults to read-only, displays secret once, and only spins after confirmation',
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

      // Revoke does not spin while the confirmation dialog is open.
      final pendingRevoke = server.pendingAction = Completer<void>();
      await openDialog(tester, find.text('Revoke'));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Revoke key').last);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      pendingRevoke.complete();
      await tester.pumpAndSettle();
      expect(server.issued, isNull);
      expect(find.text('No API keys issued.'), findsOneWidget);
    },
  );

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

  testWidgets('localizedDownloadFailure formats store session and DLsite challenge errors', (
    tester,
  ) async {
    expect(
      localizedDownloadFailure('store_session_expired'),
      t.common.downloadStoreSessionExpired,
    );
    expect(
      localizedDownloadFailure('dlsite_challenge_required'),
      t.common.downloadDlsiteChallengeRequired,
    );
  });

  testWidgets('StoreAuthDialog supports GOG OAuth, JAST login, DLsite login and itch.io dual mode', (
    tester,
  ) async {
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
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))));
    expect(find.byKey(const ValueKey('store-auth-oauth-url')), findsOneWidget);
    await tester.enterText(
      inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
      'gog-code-42',
    );
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-confirm'))));
    var last = server.operations.where((o) => o.$1 == 'credentialApproved').last.$2;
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
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-confirm'))));
    last = server.operations.where((o) => o.$1 == 'credentialApproved').last.$2;
    expect(last['id'], 'store-jast');
    expect(jsonDecode(last['credential'] as String), {
      'auth': 'jast_login',
      'email': 'jast@example.com',
      'password': 'jast-pw',
    });

    // DLsite loginId + password login
    await openDialog(tester, find.text('Connect').at(2));
    await tester.enterText(
      inDialog(find.byKey(const ValueKey('store-auth-login-id'))),
      'dl-user',
    );
    await tester.enterText(
      inDialog(find.byKey(const ValueKey('store-auth-password'))),
      'dl-pw',
    );
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-confirm'))));
    last = server.operations.where((o) => o.$1 == 'credentialApproved').last.$2;
    expect(last['id'], 'store-dlsite');
    expect(jsonDecode(last['credential'] as String), {
      'auth': 'dlsite_login',
      'loginId': 'dl-user',
      'password': 'dl-pw',
    });

    // itch.io OAuth PKCE toggle
    await openDialog(tester, find.text('Connect').at(3));
    await tap(tester, inDialog(find.text(t.extensions.authMethodOAuth)));
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-oauth-start'))));
    await tester.enterText(
      inDialog(find.byKey(const ValueKey('store-auth-oauth-code'))),
      'itch-code-7',
    );
    await tap(tester, inDialog(find.byKey(const ValueKey('store-auth-confirm'))));
    last = server.operations.where((o) => o.$1 == 'credentialApproved').last.$2;
    expect(last['id'], 'store-itch');
    expect(jsonDecode(last['credential'] as String), {
      'auth': 'itch_oauth_code',
      'code': 'itch-code-7',
      'state': 'pkce-state-1',
    });
  });
}
