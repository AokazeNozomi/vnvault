import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/app/admin_app.dart';
import 'package:vnvault_admin/core/json.dart';
import 'package:vnvault_admin/features/auth/admin_client.dart';
import 'package:vnvault_admin/features/auth/auth_controller.dart';
import 'package:vnvault_admin/ui/external_links.dart';

import 'cover_test_helpers.dart';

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
  final openedUrls = <Uri>[];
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
  bool unsyncedCatalog = false;
  bool linkedPurchases = false;
  bool available = true;
  bool includeSessions = false;
  String generation = 'generation-1';
  bool includeTitle = false;
  String? detailsTitleOverride;
  bool omitEntryId = false;
  bool includeSource = false;
  bool covers = false;
  String approval = 'a' * 64;
  String revision = 'd' * 64;
  bool includeMetadataExport = false;
  bool matchingRecord = true;
  bool damaged = false;
  bool rejectQueue = false;
  int? rejectQueueStatus;
  String? rejectQueueBody;
  bool rejectPatches = false;
  int? rejectOAuthStatus;
  String? oauthStateOverride;
  bool omitOAuthState = false;
  bool requireJastTwoFactor = false;
  String jastTwoFactorMode = 'code';
  String? jastTwoFactorState;
  String? jastTwoFactorCodeState;
  List<String> jastTwoFactorMethods = const ['email'];
  String? acceptJastTwoFactorCode;
  bool expireJastTwoFactor = false;
  int jastMagicLinkPairingNumber = 34;
  int jastMagicLinkPendingPolls = 0;
  bool jastMagicLinkTransitionsToCode = false;
  int _jastMagicLinkPollCount = 0;
  bool syncExtraExtensionConfigured = false;
  String? logoutRedirect;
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
  String title = 'Original game';
  String? matchedId;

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
      case '/auth/logout':
        return response({if (logoutRedirect != null) 'redirect': logoutRedirect});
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
          if (rejectOAuthStatus != null) {
            return http.Response('', rejectOAuthStatus!);
          }
          final id = payload['id'] as String;
          return rpc({
            'authorizeUrl': id == 'store-gog'
                ? 'https://auth.gog.com/auth?client_id=test'
                : 'https://itch.io/user/oauth?client_id=test',
            if (id == 'store-itch' && !omitOAuthState)
              'state': oauthStateOverride ?? 'pkce-state-1',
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
          final rawCredential = payload['credential'] as String?;
          Json? parsedCredential;
          if (rawCredential != null && rawCredential.startsWith('{')) {
            try {
              final decoded = jsonDecode(rawCredential);
              if (decoded is Json) parsedCredential = decoded;
            } on FormatException {
              // Non-JSON credential string.
            }
          }
          if (parsedCredential != null &&
              parsedCredential['auth'] == 'jast_magic_link_start') {
            _jastMagicLinkPollCount = 0;
            return rpc({
              'twoFactorRequired': true,
              'mode': 'magic_link',
              'state': jastTwoFactorState ?? 'st-ml-1',
              'pairingNumber': jastMagicLinkPairingNumber,
              'methods': const ['email'],
              'pending': false,
            });
          }
          if (parsedCredential != null &&
              parsedCredential['auth'] == 'jast_login' &&
              requireJastTwoFactor) {
            _jastMagicLinkPollCount = 0;
            return rpc({
              'twoFactorRequired': true,
              if (jastTwoFactorMode != 'code') 'mode': jastTwoFactorMode,
              if (jastTwoFactorMode == 'magic_link')
                'pairingNumber': jastMagicLinkPairingNumber,
              'state': jastTwoFactorState ?? 'st-1',
              'methods': jastTwoFactorMethods,
            });
          }
          if (parsedCredential != null &&
              parsedCredential['auth'] == 'jast_magic_link_poll') {
            if (expireJastTwoFactor) {
              return http.Response('two_factor_expired', 400);
            }
            final expectedState = jastTwoFactorState ?? 'st-ml-1';
            if (parsedCredential['state'] != expectedState) {
              return http.Response('two_factor_invalid', 400);
            }
            _jastMagicLinkPollCount += 1;
            if (_jastMagicLinkPollCount <= jastMagicLinkPendingPolls) {
              return rpc({
                'twoFactorRequired': true,
                'mode': 'magic_link',
                'state': expectedState,
                'pairingNumber': jastMagicLinkPairingNumber,
                'methods': const ['email'],
                'pending': true,
              });
            }
            if (jastMagicLinkTransitionsToCode) {
              return rpc({
                'twoFactorRequired': true,
                'mode': 'code',
                'state': jastTwoFactorCodeState ?? 'st-code-1',
                'methods': const ['app'],
              });
            }
          }
          if (parsedCredential != null &&
              parsedCredential['auth'] == 'jast_two_factor') {
            if (expireJastTwoFactor) {
              return http.Response('two_factor_expired', 400);
            }
            final expectedState =
                jastTwoFactorCodeState ?? jastTwoFactorState ?? 'st-1';
            if (parsedCredential['state'] != expectedState ||
                (acceptJastTwoFactorCode != null &&
                    parsedCredential['code'] != acceptJastTwoFactorCode)) {
              return http.Response('two_factor_invalid', 400);
            }
          }
          final accountId = payload['account'] as String?;
          final accounts = storeAccounts;
          if (accounts != null) {
            final target = accountId ?? 'default';
            final idx = accounts.indexWhere((a) => a['id'] == target);
            if (payload['credential'] == '') {
              if (idx >= 0) accounts.removeAt(idx);
            } else if (idx >= 0) {
              accounts[idx]['configured'] = true;
            } else {
              accounts.add({
                'id': target,
                'label': payload['label'] ?? '',
                'configured': true,
                'credentialInvalid': false,
                'canMirror': true,
                'canListUploads': false,
              });
            }
          } else {
            available = payload['credential'] != '';
            if (syncExtraExtensionConfigured) {
              for (final ext in extraExtensions) {
                if (ext['id'] == payload['id'] && ext['accounts'] == null) {
                  ext['configured'] = available;
                }
              }
            }
          }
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
          if (rejectQueueStatus != null) {
            return http.Response(rejectQueueBody ?? '', rejectQueueStatus!);
          }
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
        if (params['operation'] == 'cached' && unsyncedCatalog) {
          return rpc({
            'items': <Json>[],
            'more': false,
            'syncedAt': '',
            'snapshot': '',
          });
        }
        if (params['operation'] == 'refresh' && unsyncedCatalog) {
          unsyncedCatalog = false;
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
              if (!omitEntryId) 'id': 5,
              'title': title,
              'executable': 'game.exe',
              'folder': 'English/Example',
              'vndbId': matchedId,
            },
        ]);
      case '/api/rpc/library/details':
        return rpc({
          'metadata': {
            'title': detailsTitleOverride ?? title,
            'id': matchedId,
          },
        });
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
        overrides: [
          adminClientProvider.overrideWithValue(api),
          externalUrlOpenerProvider.overrideWithValue(openedUrls.add),
        ],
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
