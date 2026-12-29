import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/external_links.dart';
import 'package:vnvault/core/json.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/admin_error.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'fakes.dart';

final consoleOrigin = Uri.parse('https://console.example');

/// Fake RPC + Auth server test harness for Slice 6 `Downloads`, `Settings`,
/// `Stores`, `Extensions`, `Storage`, `Hosts`, and `API Keys` tests.
class ConsoleHarness {
  ConsoleHarness({
    this.signedIn = true,
    this.isAdmin = true,
    this.isWeb = true,
    this.mode = 'local',
    this.allowLocalFallback = false,
    this.user,
  });

  bool signedIn;
  bool isAdmin;
  bool isWeb;
  String mode;
  bool allowLocalFallback;
  String? user;
  int? apiKeysStatus;

  final requests = <http.Request>[];
  final openedUrls = <String>[];
  final operations = <(String action, Json payload)>[];
  final jobs = <Json>[];
  final staged = <Json>[];
  final extraExtensions = <Json>[];
  final hosts = <Json>[];
  final sessions = <Json>[];
  final downloads = <Json>[];

  Json? issuedKey;
  Completer<void>? pendingAction;
  bool enabled = true;
  bool installed = true;
  bool includeStore = false;
  bool externalStore = false;
  bool bundledSteam = false;
  bool? steamDepotAvailable;
  List<Map<String, Object?>>? storeAccounts;
  bool catalogOnly = false;
  bool available = true;
  bool includeSource = false;
  bool includeMetadataExport = false;
  bool damaged = false;
  bool inboxConfigured = true;
  bool inboxMore = false;
  int? rejectOAuthStatus;
  String? oauthStateOverride;
  bool omitOAuthState = false;
  String approval = 'a' * 64;
  String revision = 'd' * 64;
  String generation = 'generation-1';
  int extensionCatalogCalls = 0;
  int extensionInvokeCalls = 0;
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
  int? passwordStatus;
  Json? lastPasswordBody;
  List<dynamic>? lastImportedMatches;
  String? rejectAuthorizeUrl;
  final addedRepositories = <Map<String, Object?>>[];
  final envRepositories = <String>[];
  String? rejectRemoveRepositoryError;
  Map<String, Object?>? previewRepositoryResponse;

  Future<http.Response> handleHttp(http.Request req) async {
    requests.add(req);
    final params = req.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(req.body) as Json;
    http.Response response(Object data, [int code = 200]) => http.Response(
      jsonEncode(data),
      code,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    switch (req.url.path) {
      case '/auth/status':
        final resolvedUser = user ?? (mode == 'oidc' ? 'oidc:reader' : 'local:reader');
        return response({
          'mode': mode,
          'admin': isAdmin,
          'authenticated': signedIn,
          'allowLocalFallback': allowLocalFallback,
          'hasLocalAccount': mode == 'local',
          'user': signedIn ? resolvedUser : null,
        });
      case '/auth/password':
        lastPasswordBody = params;
        if (passwordStatus != null) return http.Response('', passwordStatus!);
        return response({'ok': true});
      case '/auth/api-keys':
        if (apiKeysStatus != null) return http.Response('', apiKeysStatus!);
        if (!signedIn) return http.Response('', 401);
        if (req.method == 'POST') {
          issuedKey = {
            ...params,
            'id': 'key-1',
            'createdAt': '2026-01-01T00:00:00Z',
          };
          return response({'id': 'key-1', 'token': 'one-time-key'});
        }
        return response({
          'keys': [?issuedKey],
        });
      case '/auth/api-keys/revoke':
        await pendingAction?.future;
        issuedKey = null;
        return response({'ok': true});
      default:
        return http.Response('', 404);
    }
  }

  Future<String> handleAdminExecute(String action, String rawPayload) async {
    final payload = decodeJsonObject(rawPayload);
    operations.add((action, payload));

    switch (action) {
      case 'startStoreOAuth':
        if (rejectOAuthStatus != null) {
          throw AdminStatusError(rejectOAuthStatus!);
        }
        final id = payload['id'] as String;
        return jsonEncode({
          'authorizeUrl':
              rejectAuthorizeUrl ??
              (id == 'store-gog'
                  ? 'https://auth.gog.com/auth?client_id=test'
                  : 'https://itch.io/user/oauth?client_id=test'),
          if (id == 'store-itch' && !omitOAuthState)
            'state': oauthStateOverride ?? 'pkce-state-1',
        });

      case 'configureApproved':
        if (payload['expectedApproval'] != approval ||
            payload['expectedRevision'] != revision) {
          throw ServerpodClientBadRequest('stale_extension_review');
        }
        if (payload['action'] == 'remove') {
          installed = false;
        } else {
          enabled = payload['action'] == 'enable';
        }
        return jsonEncode({});

      case 'credentialApproved':
        if (payload['expectedApproval'] != approval ||
            payload['expectedRevision'] != revision) {
          throw ServerpodClientBadRequest('stale_extension_review');
        }
        final rawCredential = payload['credential'] as String?;
        Json? parsedCredential;
        if (rawCredential != null && rawCredential.startsWith('{')) {
          try {
            final decoded = jsonDecode(rawCredential);
            if (decoded is Json) parsedCredential = decoded;
          } on FormatException {
            // Non-JSON credential.
          }
        }
        if (parsedCredential != null &&
            parsedCredential['auth'] == 'jast_magic_link_start') {
          _jastMagicLinkPollCount = 0;
          return jsonEncode({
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
          return jsonEncode({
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
            throw ServerpodClientBadRequest('two_factor_expired');
          }
          final expectedState = jastTwoFactorState ?? 'st-ml-1';
          if (parsedCredential['state'] != expectedState) {
            throw ServerpodClientBadRequest('two_factor_invalid');
          }
          _jastMagicLinkPollCount += 1;
          if (_jastMagicLinkPollCount <= jastMagicLinkPendingPolls) {
            return jsonEncode({
              'twoFactorRequired': true,
              'mode': 'magic_link',
              'state': expectedState,
              'pairingNumber': jastMagicLinkPairingNumber,
              'methods': const ['email'],
              'pending': true,
            });
          }
          if (jastMagicLinkTransitionsToCode) {
            return jsonEncode({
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
            throw ServerpodClientBadRequest('two_factor_expired');
          }
          final expectedState =
              jastTwoFactorCodeState ?? jastTwoFactorState ?? 'st-1';
          if (parsedCredential['state'] != expectedState ||
              (acceptJastTwoFactorCode != null &&
                  parsedCredential['code'] != acceptJastTwoFactorCode)) {
            throw ServerpodClientBadRequest('two_factor_invalid');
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
        return jsonEncode({});

      case 'installApproved':
        if (!payload.containsKey('expectedRevision') ||
            payload['expectedRevision'] != (includeSource ? revision : null)) {
          throw ServerpodClientBadRequest('stale_extension_review');
        }
        includeSource = true;
        return jsonEncode({});

      case 'cancelDownload':
      case 'retryDownload':
        final job = jobs.singleWhere((row) => row['id'] == payload['id']);
        final cancel = action == 'cancelDownload';
        job['canCancel'] = !cancel;
        job['canRetry'] = cancel;
        job['state'] = cancel ? 'cancelled' : 'queued';
        return jsonEncode({});

      case 'inbox':
        return jsonEncode({
          'configured': inboxConfigured,
          'items': staged,
          'stagedBytes': 512,
          'freeBytes': 1048576,
          'count': staged.length,
          'more': inboxMore,
        });

      case 'verifyStaged':
      case 'removeStaged':
        if (action == 'removeStaged' && !damaged) staged.clear();
        return jsonEncode({'ok': !damaged});

      case 'promoteStaged':
        return jsonEncode({
          'ok': true,
          'destination': payload['destinationKind'] == 'patch'
              ? 'Patches/Series/One/${payload['targetName']}'
              : 'managed/${payload['targetName']}',
          'files': 2,
        });

      case 'stop':
      case 'detach':
        if (payload['generation'] != generation) {
          throw const AdminStatusError(409);
        }
        if (action == 'stop') sessions.clear();
        return jsonEncode({'ok': true});

      case 'rescan':
        return jsonEncode({'ok': true, 'count': 7});

      case 'import':
        lastImportedMatches = payload['matches'] as List<dynamic>?;
        return jsonEncode({'ok': true, 'count': lastImportedMatches?.length ?? 0});

      case 'listHiddenStoreItems':
        return jsonEncode({'items': const <Json>[]});

      case 'previewRepository':
        return jsonEncode(
          previewRepositoryResponse ??
              {
                'url': payload['url'],
                'alreadyConfigured':
                    envRepositories.contains(payload['url']) ||
                    addedRepositories.any((r) => r['url'] == payload['url']),
                'extensions': [
                  {
                    'id': 'metadata-community',
                    'name': 'Community',
                    'version': '1.0.0',
                    'sha256': 'c' * 64,
                    'approval': 'a' * 64,
                    'authHost': 'api.community.example',
                    'hosts': ['api.community.example'],
                  },
                ],
                'declaredHosts': const ['api.community.example'],
                'newHosts': const ['api.community.example'],
              },
        );

      case 'addRepository':
        addedRepositories.add({
          'url': payload['url'],
          'source': 'ui',
          'hosts': payload['hosts'] ?? const <String>[],
          'removable': true,
        });
        return jsonEncode({
          'url': payload['url'],
          'hosts': payload['hosts'] ?? const <String>[],
        });

      case 'removeRepository':
        if (rejectRemoveRepositoryError != null) {
          throw ServerpodClientBadRequest(rejectRemoveRepositoryError!);
        }
        addedRepositories.removeWhere((r) => r['url'] == payload['url']);
        return jsonEncode({'ok': true});

      case 'overview':
      default:
        return jsonEncode({
          'storage': {'bytes': 1048576, 'freeBytes': 524288},
          'hosts': hosts,
          'sessions': [
            for (final s in sessions) {...s, 'generation': generation},
          ],
          'jobs': jobs,
          'stores': const <Json>[],
        });
    }
  }

  Future<String> handleExtensionCatalog() async {
    extensionCatalogCalls++;
    return jsonEncode({
      'repositories': [
        'bundled',
        ...envRepositories,
        for (final r in addedRepositories) r['url']! as String,
      ],
      'repositoryDetails': [
        {
          'url': 'bundled',
          'source': 'bundled',
          'hosts': const <String>[],
          'removable': false,
        },
        for (final url in envRepositories)
          {
            'url': url,
            'source': 'env',
            'hosts': const <String>[],
            'removable': false,
          },
        ...addedRepositories,
      ],
      'extensions': [
        if (installed)
          {
            'id': 'metadata-vndb',
            'name': 'VNDB',
            'version': '1.0.0',
            'repository': 'https://catalog.example/index.json',
            'approval': approval,
            'revision': revision,
            'authHost': 'api.vndb.org',
            'enabled': enabled,
            'configured': available,
            'kind': 'metadata',
          },
        if (includeSource)
          {
            'id': 'metadata-new',
            'name': 'New Metadata',
            'version': '1.0.0',
            'repository': 'bundled',
            'approval': approval,
            'revision': revision,
            'authHost': 'example.org',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
        if (includeMetadataExport)
          {
            'id': 'metadata-erogamescape',
            'name': 'ErogameScape',
            'version': '1.0.0',
            'repository': 'bundled',
            'approval': approval,
            'revision': revision,
            'enabled': true,
            'configured': available,
            'kind': 'metadata',
          },
        if (includeStore)
          {
            'id': bundledSteam
                ? 'store-steam'
                : externalStore
                ? 'store-steam'
                : 'store-test',
            'name': bundledSteam ? 'Steam' : 'Example Store',
            'version': '1.0.0',
            'repository': bundledSteam
                ? 'bundled'
                : 'https://third.example/index.json',
            'approval': approval,
            'revision': revision,
            'authHost': bundledSteam
                ? 'api.steampowered.com'
                : 'example.org',
            if (bundledSteam && steamDepotAvailable != null)
              'steamDepotAvailable': steamDepotAvailable,
            'enabled': enabled,
            'configured': available,
            'canMirror': !catalogOnly,
            'kind': 'store',
            if (storeAccounts != null) 'accounts': storeAccounts,
          },
        ...extraExtensions,
      ],
    });
  }

  Future<String> handleExtensionRepository(String url) async => jsonEncode({
    'extensions': [
      {
        'id': 'metadata-new',
        'name': 'New Metadata',
        'version': '1.0.0',
        'sha256': 'b' * 64,
        'approval': approval,
        'authHost': 'example.org',
        'hosts': const ['example.org'],
      },
    ],
  });

  Future<String> handleExtensionInvoke(
    String id,
    String operation,
    String input,
  ) async {
    extensionInvokeCalls++;
    return jsonEncode({
      'items': const <Json>[],
      'more': false,
      'syncedAt': '2026-01-01T00:00:00Z',
      'snapshot': 'snap-1',
    });
  }

  late final FakeConsoleClient client = FakeConsoleClient(this);
  late final FakeLibraryConnection connection = FakeLibraryConnection(
    online: true,
    client: client,
  );
  late final AuthController auth = AuthController(
    webOverride: isWeb,
    baseUriOverride: consoleOrigin,
    httpClient: MockClient(handleHttp),
  );

  List<Object> overrides({bool? webOverride, bool? adminOverride}) => [
    isWebPlatformProvider.overrideWithValue(webOverride ?? isWeb),
    hasServerConnectionProvider.overrideWithValue(true),
    isAdminProvider.overrideWithValue(adminOverride ?? isAdmin),
    isPrivateVaultProvider.overrideWithValue(false),
    optionalAuthControllerProvider.overrideWithValue(auth),
    connectionProvider.overrideWithValue(connection),
    gameRuntimeProvider.overrideWithValue(GameRuntime()),
    preferencesStoreProvider.overrideWithValue(FakeLibraryDatabase()),
    transfersControllerProvider.overrideWithBuild(
      (ref, controller) => (
        queue: const [],
        active: null,
        progress: null,
        downloadedBytes: null,
        totalBytes: null,
      ),
    ),
    externalUrlLauncherProvider.overrideWithValue((raw) async {
      openedUrls.add(raw);
      return true;
    }),
  ];

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    double width = 1280,
    double height = 900,
    bool? webOverride,
    bool? adminOverride,
    bool initAuth = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.reset);
    if (initAuth) {
      await tester.runAsync(() => auth.refreshStatus());
    }
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          key: UniqueKey(),
          overrides: overrides(
            webOverride: webOverride,
            adminOverride: adminOverride,
          ).cast(),
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            themeMode: ThemeMode.dark,
            home: Scaffold(body: home),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

class FakeConsoleClient extends Fake implements Client {
  FakeConsoleClient(this.harness);
  final ConsoleHarness harness;

  @override
  EndpointAdmin get admin => _FakeAdmin(harness);

  @override
  EndpointExtension get extension => _FakeExtension(harness);
}

class _FakeAdmin extends Fake implements EndpointAdmin {
  _FakeAdmin(this.harness);
  final ConsoleHarness harness;

  @override
  Future<String> execute(String action, String payload) =>
      harness.handleAdminExecute(action, payload);
}

class _FakeExtension extends Fake implements EndpointExtension {
  _FakeExtension(this.harness);
  final ConsoleHarness harness;

  @override
  Future<String> catalog() => harness.handleExtensionCatalog();

  @override
  Future<String> repository(String url) =>
      harness.handleExtensionRepository(url);

  @override
  Future<String> invoke(String id, String operation, String input) =>
      harness.handleExtensionInvoke(id, operation, input);
}

Finder inDialog(Finder finder) =>
    find.descendant(of: find.byType(AlertDialog), matching: finder);

Future<void> tapAndSettle(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}
