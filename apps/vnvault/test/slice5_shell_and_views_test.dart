import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/core/local_workspace_database.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/auth/auth_model.dart';
import 'package:vnvault/features/auth/connect_server_dialog.dart';
import 'package:vnvault/features/auth/session_token_store.dart';
import 'package:vnvault/features/auth/web_sign_in_view.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/add_game_dialog.dart';
import 'package:vnvault/features/library/cover_picker_dialog.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_view.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/stores/stores_controller.dart';
import 'package:vnvault/features/vault/unlock_view.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/art.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'support/fakes.dart';

final _pixelPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
  '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
final _pixelPngBase64 = base64Encode(_pixelPngBytes);

class _MemoryTokenStore implements SessionTokenStore {
  final tokens = <String, String>{};
  Uri? lastOrigin;

  @override
  Future<String?> read(Uri origin) async => tokens[normalizeOriginKey(origin)];

  @override
  Future<void> write(Uri origin, String token) async {
    tokens[normalizeOriginKey(origin)] = token;
  }

  @override
  Future<void> delete(Uri origin) async {
    tokens.remove(normalizeOriginKey(origin));
  }

  @override
  Future<Uri?> readLastOrigin() async => lastOrigin;

  @override
  Future<void> writeLastOrigin(Uri origin) async {
    lastOrigin = origin;
  }

  @override
  Future<void> clearLastOrigin() async {
    lastOrigin = null;
  }
}

class _FakeExtensionEndpoint extends Fake implements EndpointExtension {
  _FakeExtensionEndpoint({required this.catalogResponse, this.onInvoke});

  final Map<String, dynamic> catalogResponse;
  final Future<String> Function(String id, String operation, String input)?
  onInvoke;
  final invocations = <(String id, String op, Map<String, dynamic> input)>[];

  @override
  Future<String> catalog() async => jsonEncode(catalogResponse);

  @override
  Future<String> invoke(String id, String operation, String input) async {
    final decoded = jsonDecode(input) as Map<String, dynamic>;
    invocations.add((id, operation, decoded));
    if (onInvoke != null) return onInvoke!(id, operation, input);
    return jsonEncode({
      'items': const <Map<String, dynamic>>[],
      'more': false,
      'syncedAt': '2026-01-01T00:00:00Z',
      'snapshot': 'snap-1',
    });
  }
}

class _FakeAdminEndpoint extends Fake implements EndpointAdmin {
  _FakeAdminEndpoint({this.onExecute});

  final Future<String> Function(String action, Map<String, dynamic> payload)?
  onExecute;
  final commands = <(String action, Map<String, dynamic> payload)>[];

  @override
  Future<String> execute(String action, String payload) async {
    final decoded = jsonDecode(payload) as Map<String, dynamic>;
    commands.add((action, decoded));
    if (onExecute != null) return onExecute!(action, decoded);
    return jsonEncode({'ok': true});
  }
}

class _FullFakeClient extends Fake implements Client {
  _FullFakeClient({this.adminEndpoint, this.extensionEndpoint});

  final EndpointAdmin? adminEndpoint;
  final EndpointExtension? extensionEndpoint;

  @override
  EndpointAdmin get admin =>
      adminEndpoint ?? (throw UnimplementedError('admin'));

  @override
  EndpointExtension get extension =>
      extensionEndpoint ?? (throw UnimplementedError('extension'));
}

Widget _wrap(Widget child, {List<Object> overrides = const []}) =>
    TranslationProvider(
      child: ProviderScope(
        overrides: overrides.cast(),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          darkTheme: buildAppTheme(Brightness.dark),
          themeMode: ThemeMode.dark,
          builder: (_, inner) => AppBackdropScope(child: inner!),
          home: child,
        ),
      ),
    );

void main() {
  group('WebSignInView & DeviceApproveView', () {
    testWidgets('OIDC suppresses auto-login on ?error=oidc_denied and offers local fallback', (
      tester,
    ) async {
      final navigated = <Uri>[];
      final auth = AuthController(
        webOverride: true,
        baseUriOverride: Uri.parse(
          'https://library.example.org/?error=oidc_denied',
        ),
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/status') {
            return http.Response(
              jsonEncode({
                'mode': 'oidc',
                'providerName': 'Authelia',
                'authenticated': false,
                'autoLogin': true,
                'allowLocalFallback': true,
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.runAsync(() => auth.refreshStatus());
      await tester.pumpWidget(
        _wrap(WebSignInView(auth: auth, onNavigate: navigated.add)),
      );
      await tester.pumpAndSettle();

      expect(navigated, isEmpty);
      expect(find.text('Sign-in was cancelled or denied.'), findsOneWidget);
      expect(find.text('Sign in with Authelia'), findsOneWidget);
      expect(find.text('Access token'), findsNothing);

      await tester.tap(find.text('Use username & password'));
      await tester.pumpAndSettle();
      expect(find.text('Username'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
    });

    testWidgets('OIDC auto-redirects once when autoLogin is true and unsuppressed', (
      tester,
    ) async {
      final navigated = <Uri>[];
      final auth = AuthController(
        webOverride: true,
        baseUriOverride: Uri.parse('https://library.example.org/'),
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/status') {
            return http.Response(
              jsonEncode({
                'mode': 'oidc',
                'providerName': 'Authelia',
                'authenticated': false,
                'autoLogin': true,
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.runAsync(() => auth.refreshStatus());
      await tester.pumpWidget(
        _wrap(WebSignInView(auth: auth, onNavigate: navigated.add)),
      );
      await tester.pumpAndSettle();

      expect(navigated, [Uri.parse('https://library.example.org/auth/oidc/login')]);
    });

    testWidgets('OIDC redirect preserves allow-listed pairing params and strips arbitrary params', (
      tester,
    ) async {
      final navigated = <Uri>[];
      final auth = AuthController(
        webOverride: true,
        baseUriOverride: Uri.parse('https://library.example.org/'),
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/status') {
            return http.Response(
              jsonEncode({
                'mode': 'oidc',
                'providerName': 'Authelia',
                'authenticated': false,
                'autoLogin': true,
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.runAsync(() => auth.refreshStatus());
      await tester.pumpWidget(
        _wrap(
          WebSignInView(
            auth: auth,
            pairingParams: const {
              'pair': '1',
              'handoff': '1',
              'deviceName': 'Steam Deck',
              'codeChallenge': 'abc123_DEF-456',
              'userCode': 'ABCD-2345',
              'redirect': 'https://evil.example',
              'extra': 'drop-me',
            },
            onNavigate: navigated.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(navigated, hasLength(1));
      expect(navigated.single.path, '/auth/oidc/login');
      expect(navigated.single.queryParameters, {
        'pair': '1',
        'handoff': '1',
        'deviceName': 'Steam Deck',
        'codeChallenge': 'abc123_DEF-456',
        'userCode': 'ABCD-2345',
      });
      expect(
        auth.oidcLoginUri(
          pairingParams: const {'pair': '0', 'evil': '1'},
        ).queryParameters,
        isEmpty,
      );
    });

    testWidgets('setupRequired renders first-run admin setup with 12-char min', (
      tester,
    ) async {
      final auth = AuthController(
        webOverride: true,
        baseUriOverride: Uri.parse('https://library.example.org/'),
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/status') {
            return http.Response(
              jsonEncode({
                'mode': 'local',
                'authenticated': false,
                'setupRequired': true,
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.runAsync(() => auth.refreshStatus());
      await tester.pumpWidget(_wrap(WebSignInView(auth: auth)));
      await tester.pumpAndSettle();

      expect(find.text('Create administrator account'), findsWidgets);
      expect(find.text('At least 12 characters'), findsOneWidget);
      expect(find.text('Access token'), findsNothing);
    });

    testWidgets('DeviceApproveView handles handoff=1 and generates pairing code', (
      tester,
    ) async {
      final auth = AuthController(
        webOverride: true,
        baseUriOverride: Uri.parse('https://library.example.org/'),
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/device/authorize') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['handoff'], isTrue);
            expect(body['deviceName'], 'Steam Deck');
            expect(body['codeChallenge'], 'challenge-123');
            return http.Response(
              jsonEncode({'pairingCode': 'HJKL-9876', 'expiresIn': 60}),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        _wrap(
          DeviceApproveView(
            auth: auth,
            queryParams: const {
              'pair': '1',
              'handoff': '1',
              'deviceName': 'Steam Deck',
              'codeChallenge': 'challenge-123',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Steam Deck'), findsOneWidget);
      await tester.tap(find.text('Approve & Generate Code'));
      await tester.pumpAndSettle();
      expect(find.text('HJKL-9876'), findsOneWidget);
    });
  });

  group('ConnectServerDialog & UnlockForm', () {
    testWidgets('ConnectServerDialog supports 302 handoff pairing without access token field', (
      tester,
    ) async {
      final opened = <String>[];
      var connected = false;
      final store = _MemoryTokenStore();
      final auth = AuthController(
        tokenStore: store,
        webOverride: false,
        httpClient: MockClient((req) async {
          if (req.url.path == '/auth/device/start') {
            return http.Response('', 302, headers: {'location': 'https://sso.example'});
          }
          if (req.url.path == '/auth/device/poll') {
            return http.Response(jsonEncode({'token': 'tok-handoff'}), 200);
          }
          if (req.url.path == '/api/rpc/library/capabilities') {
            return http.Response(
              jsonEncode(jsonEncode({'mode': 'external', 'admin': true})),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: ConnectServerDialog(
              auth: auth,
              openBrowser: (url) async {
                opened.add(url);
                return true;
              },
              onConnected: () => connected = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Access token'), findsNothing);
      await tester.enterText(
        find.byType(TextField).first,
        'https://library.example.org',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in with Browser (SSO)'));
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single, contains('handoff=1'));
      await tester.enterText(find.byType(TextField).first, 'WXYZ-2345');
      await tester.tap(find.widgetWithText(FilledButton, 'Verify Code'));
      await tester.pumpAndSettle();

      expect(connected, isTrue);
      expect(await store.read(Uri.parse('https://library.example.org/')), 'tok-handoff');
    });

    testWidgets('UnlockForm enforces a no-op ephemeral SessionTokenStore', (
      tester,
    ) async {
      late SessionTokenStore passedStore;
      UnlockAction? gotAction;
      String? gotToken;
      String? gotPass;

      await tester.pumpWidget(
        _wrap(
          UnlockForm(
            configured: () async => false,
            authFactory: (ephemeralStore) {
              passedStore = ephemeralStore;
              return AuthController(
                tokenStore: ephemeralStore,
                webOverride: false,
                verifyCapabilities: (origin, token) async =>
                    const AuthStatus(mode: 'local', authenticated: true),
                httpClient: MockClient((req) async {
                  if (req.url.path == '/auth/device/login') {
                    return http.Response(
                      jsonEncode({'token': 'ephemeral-tok'}),
                      200,
                    );
                  }
                  return http.Response('', 404);
                }),
              );
            },
            onCancel: () {},
            onUnlock: (action, server, token, pass) async {
              gotAction = action;
              gotToken = token;
              gotPass = pass;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Access token'), findsNothing);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://vault.example.org');
      await tester.enterText(fields.at(1), 'alice');
      await tester.enterText(fields.at(2), 'secret-pw-1234');
      await tester.enterText(fields.at(3), 'vault-passphrase-123');
      await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
      await tester.pumpAndSettle();

      expect(gotAction, UnlockAction.initialize);
      expect(gotToken, 'ephemeral-tok');
      expect(gotPass, 'vault-passphrase-123');
      expect(
        await passedStore.read(Uri.parse('https://vault.example.org/')),
        isNull,
      );
      expect(await passedStore.readLastOrigin(), isNull);
    });
  });

  group('StoresController, AppShell store re-click sync, and LibraryView shelf', () {
    test('StoresController loads linked stores, syncs empty cache, hides/unhides, and sends titles on queueDownloads', () async {
      final admin = _FakeAdminEndpoint(
        onExecute: (action, payload) async {
          if (action == 'listHiddenStoreItems') {
            return jsonEncode({
              'items': [
                {
                  'store': 'store-steam',
                  'account': 'main',
                  'productId': '200',
                  'hiddenAt': '2026-01-01T00:00:00Z',
                },
              ],
            });
          }
          if (action == 'queueDownloads') {
            return jsonEncode({'count': 1});
          }
          return jsonEncode({'ok': true});
        },
      );
      final ext = _FakeExtensionEndpoint(
        catalogResponse: {
          'extensions': [
            {
              'id': 'store-steam',
              'name': 'Steam',
              'kind': 'store',
              'enabled': true,
              'configured': true,
              'accounts': [
                {'id': 'main', 'label': 'Main', 'configured': true},
                {'id': 'alt', 'label': 'Alt', 'configured': true},
              ],
            },
          ],
        },
        onInvoke: (id, op, input) async {
          final body = jsonDecode(input) as Map<String, dynamic>;
          final acc = body['account'] ?? 'default';
          if (op == 'cached') {
            return jsonEncode({
              'items': const <Map<String, dynamic>>[],
              'more': false,
              'syncedAt': '',
              'snapshot': 'snap-0',
            });
          }
          return jsonEncode({
            'items': [
              {
                'id': acc == 'alt' ? '300' : '200',
                'title': acc == 'alt' ? 'Alt Game' : 'Main Game',
              },
            ],
            'more': false,
            'syncedAt': '2026-01-02T00:00:00Z',
            'snapshot': 'snap-$acc',
          });
        },
      );
      final connection = FakeLibraryConnection(
        online: true,
        client: _FullFakeClient(adminEndpoint: admin, extensionEndpoint: ext),
      );
      final container = ProviderContainer(
        overrides: [
          hasServerConnectionProvider.overrideWithValue(true),
          isAdminProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(connection),
        ],
      );
      addTearDown(container.dispose);

      await container.read(storesControllerProvider.notifier).loadStores();
      expect(container.read(storesControllerProvider).stores.single.name, 'Steam');

      await container
          .read(storesControllerProvider.notifier)
          .selectStore('store-steam');
      final slice = container
          .read(storesControllerProvider)
          .catalogFor('store-steam');
      expect(ext.invocations.any((e) => e.$2 == 'cached'), isTrue);
      expect(ext.invocations.any((e) => e.$2 == 'refresh'), isTrue);
      expect(slice.items, hasLength(2));
      expect(slice.hiddenCount, 1);
      expect(slice.items.firstWhere((i) => i.productId == '200').hidden, isTrue);
      expect(
        slice.items.firstWhere((i) => i.productId == '200').coverUrl,
        'https://example.invalid/api/v1/artwork/steam/200/capsule',
      );

      await container.read(storesControllerProvider.notifier).unhideStoreItem(
            storeId: 'store-steam',
            accountId: 'main',
            productId: '200',
          );
      expect(
        container
            .read(storesControllerProvider)
            .catalogFor('store-steam')
            .hiddenCount,
        0,
      );

      final count = await container
          .read(storesControllerProvider.notifier)
          .queueDownloads(
            storeId: 'store-steam',
            accountId: 'alt',
            productIds: ['300'],
            snapshot: 'snap-alt',
            titles: {'300': 'Alt Game'},
          );
      expect(count, 1);
      final lastQueue = admin.commands.last;
      expect(lastQueue.$1, 'queueDownloads');
      expect(lastQueue.$2['titles'], {'300': 'Alt Game'});
      expect(lastQueue.$2['account'], 'alt');
    });

    test('StoresController builds artwork proxy URLs for DLsite and coverUrl-equipped stores', () async {
      final admin = _FakeAdminEndpoint(
        onExecute: (_, _) async => jsonEncode({'items': const <Map<String, dynamic>>[]}),
      );
      final ext = _FakeExtensionEndpoint(
        catalogResponse: {
          'extensions': [
            {
              'id': 'store-dlsite',
              'name': 'DLsite',
              'kind': 'store',
              'enabled': true,
              'configured': true,
              'accounts': [
                {'id': 'default', 'label': 'Primary', 'configured': true},
              ],
            },
            {
              'id': 'store-jast',
              'name': 'JAST',
              'kind': 'store',
              'enabled': true,
              'configured': true,
              'accounts': [
                {'id': 'alt', 'label': 'Alt', 'configured': true},
              ],
            },
          ],
        },
        onInvoke: (id, op, input) async {
          if (op == 'cached') {
            return jsonEncode({
              'items': const <Map<String, dynamic>>[],
              'more': false,
              'syncedAt': '',
              'snapshot': 'snap-0',
            });
          }
          if (id == 'store-dlsite') {
            return jsonEncode({
              'items': [
                {'id': 'RJ01014447', 'title': 'DLsite Work'},
              ],
              'more': false,
              'syncedAt': '2026-01-02T00:00:00Z',
              'snapshot': 'snap-dl',
            });
          }
          return jsonEncode({
            'items': [
              {
                'id': '42',
                'title': 'With Cover',
                'coverUrl': 'https://app.jaststore.com/media/image/42.jpg',
              },
              {'id': '43', 'title': 'Without Cover'},
            ],
            'more': false,
            'syncedAt': '2026-01-02T00:00:00Z',
            'snapshot': 'snap-jast',
          });
        },
      );
      final connection = FakeLibraryConnection(
        online: true,
        client: _FullFakeClient(adminEndpoint: admin, extensionEndpoint: ext),
      );
      final container = ProviderContainer(
        overrides: [
          hasServerConnectionProvider.overrideWithValue(true),
          isAdminProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(connection),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(storesControllerProvider.notifier);
      await notifier.loadStores();
      await notifier.selectStore('store-dlsite');
      await notifier.selectStore('store-jast');

      final dlItem = container
          .read(storesControllerProvider)
          .catalogFor('store-dlsite')
          .items
          .single;
      expect(
        dlItem.coverUrl,
        'https://example.invalid/api/v1/artwork/store/store-dlsite/default/RJ01014447',
      );
      final jastItems = container
          .read(storesControllerProvider)
          .catalogFor('store-jast')
          .items;
      expect(
        jastItems.firstWhere((i) => i.productId == '42').coverUrl,
        'https://example.invalid/api/v1/artwork/store/store-jast/alt/42',
      );
      expect(
        jastItems.firstWhere((i) => i.productId == '43').coverUrl,
        isNull,
      );
    });

    test('StoresController preserves subpath webOrigin and rejects invalid store productIds', () async {
      final admin = _FakeAdminEndpoint(
        onExecute: (_, _) async => jsonEncode({'items': const <Map<String, dynamic>>[]}),
      );
      final ext = _FakeExtensionEndpoint(
        catalogResponse: {
          'extensions': [
            {
              'id': 'store-dlsite',
              'name': 'DLsite',
              'kind': 'store',
              'enabled': true,
              'configured': true,
            },
          ],
        },
        onInvoke: (id, op, input) async {
          if (op == 'cached') {
            return jsonEncode({
              'items': const <Map<String, dynamic>>[],
              'more': false,
              'syncedAt': '',
              'snapshot': 'snap-0',
            });
          }
          return jsonEncode({
            'items': [
              {'id': 'RJ01014447', 'title': 'Valid Subpath'},
              {'id': '.', 'title': 'Dot'},
              {'id': 'foo..bar', 'title': 'Contains DotDot'},
              {'id': 'a/b', 'title': 'Contains Slash'},
              {'id': r'a\b', 'title': 'Contains Backslash'},
              {'id': ' ', 'title': 'Blank?'},
            ],
            'more': false,
            'syncedAt': '2026-01-02T00:00:00Z',
            'snapshot': 'snap-dl',
          });
        },
      );
      final connection = FakeLibraryConnection(
        online: true,
        origin: Uri.parse('https://example.invalid/vnvault/'),
        client: _FullFakeClient(adminEndpoint: admin, extensionEndpoint: ext),
      );
      final container = ProviderContainer(
        overrides: [
          hasServerConnectionProvider.overrideWithValue(true),
          isAdminProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(connection),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(storesControllerProvider.notifier);
      await notifier.loadStores();
      await notifier.selectStore('store-dlsite');

      final items = container
          .read(storesControllerProvider)
          .catalogFor('store-dlsite')
          .items;
      expect(
        items.firstWhere((i) => i.productId == 'RJ01014447').coverUrl,
        'https://example.invalid/vnvault/api/v1/artwork/store/store-dlsite/default/RJ01014447',
      );
      expect(items.firstWhere((i) => i.productId == '.').coverUrl, isNull);
      expect(items.firstWhere((i) => i.productId == 'foo..bar').coverUrl, isNull);
      expect(items.firstWhere((i) => i.productId == 'a/b').coverUrl, isNull);
      expect(items.firstWhere((i) => i.productId == r'a\b').coverUrl, isNull);
      expect(items.firstWhere((i) => i.productId == ' ').coverUrl, isNull);
    });

    testWidgets('LibraryView renders 2:3 GameBoxCover with zero overlay text and no manual Sync button', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final localDb = LocalWorkspaceDatabase.memory();
      addTearDown(localDb.close);
      await tester.runAsync(
        () => localDb.addGame(
          title: 'Local Novel',
          folderPath: 'C:/Games/LocalNovel',
          executablePath: 'game.exe',
        ),
      );
      final database = FakeLibraryDatabase();
      final connection = FakeLibraryConnection(online: true);

      await tester.pumpWidget(
        _wrap(
          const Scaffold(body: LibraryView(source: AllGamesSource())),
          overrides: [
            hasServerConnectionProvider.overrideWithValue(true),
            isAdminProvider.overrideWithValue(false),
            isPrivateVaultProvider.overrideWithValue(false),
            optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
            connectionProvider.overrideWithValue(connection),
            preferencesStoreProvider.overrideWithValue(database),
            transfersControllerProvider.overrideWithBuild(
              (ref, controller) => (
                queue: const [],
                active: null,
                progress: null,
                downloadedBytes: null,
                totalBytes: null,
              ),
            ),
            libraryProvider.overrideWithBuild(
              (ref, controller) async => (
                novels: [
                  Novel(10, 'Server Novel', 'server-novel', false, {
                    'developers': [
                      {'name': 'Studio A'},
                    ],
                  }),
                ],
                refreshing: false,
                stale: false,
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Refresh'), findsNothing);
      expect(find.text('Sync'), findsNothing);
      expect(find.byType(GameBoxCover), findsNWidgets(2));
      for (final aspect in tester.widgetList<AspectRatio>(
        find.descendant(
          of: find.byType(GameBoxCover),
          matching: find.byType(AspectRatio),
        ),
      )) {
        expect(aspect.aspectRatio, closeTo(2 / 3, 0.001));
      }
      expect(find.text('Local Novel'), findsWidgets);
      expect(find.text('Server Novel'), findsWidgets);
      expect(find.text('Studio A'), findsOneWidget);
      // No checkmark badge overlay inside cover widget.
      expect(
        find.descendant(
          of: find.byType(GameBoxCover),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
    });

    testWidgets('Re-clicking selected store in AppShell sidebar triggers sync refresh', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final ext = _FakeExtensionEndpoint(
        catalogResponse: {
          'extensions': [
            {
              'id': 'store-dlsite',
              'name': 'DLsite',
              'kind': 'store',
              'enabled': true,
              'configured': true,
              'accounts': [
                {'id': 'default', 'label': 'Primary', 'configured': true},
              ],
            },
          ],
        },
      );
      final admin = _FakeAdminEndpoint(
        onExecute: (action, payload) async =>
            jsonEncode({'items': const <Map<String, dynamic>>[]}),
      );
      final connection = FakeLibraryConnection(
        online: true,
        client: _FullFakeClient(adminEndpoint: admin, extensionEndpoint: ext),
      );
      final db = FakeLibraryDatabase();

      await tester.pumpWidget(
        _wrap(
          AppShell(onDisconnect: () async {}),
          overrides: [
            hasServerConnectionProvider.overrideWithValue(true),
            isAdminProvider.overrideWithValue(true),
            isPrivateVaultProvider.overrideWithValue(false),
            connectionProvider.overrideWithValue(connection),
            gameRuntimeProvider.overrideWithValue(GameRuntime()),
            preferencesStoreProvider.overrideWithValue(db),
            libraryProvider.overrideWithBuild(
              (ref, controller) async => (
                novels: const <Novel>[],
                refreshing: false,
                stale: false,
              ),
            ),
            transfersControllerProvider.overrideWithBuild(
              (ref, controller) => (
                queue: const [],
                active: null,
                progress: null,
                downloadedBytes: null,
                totalBytes: null,
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('STORES'), findsOneWidget);
      await tester.tap(find.text('DLsite'));
      await tester.pumpAndSettle();
      final beforeSyncs = ext.invocations.where((e) => e.$2 == 'refresh').length;

      // Re-click the already selected store.
      await tester.tap(find.text('DLsite').first);
      await tester.pumpAndSettle();
      final afterSyncs = ext.invocations.where((e) => e.$2 == 'refresh').length;
      expect(afterSyncs, greaterThan(beforeSyncs));
    });

    testWidgets('AddGameDialog saves a local game into LocalWorkspaceDatabase', (
      tester,
    ) async {
      final localDb = LocalWorkspaceDatabase.memory();
      addTearDown(localDb.close);

      await tester.pumpWidget(
        _wrap(Scaffold(body: AddGameDialog(database: localDb))),
      );
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Added Title');
      await tester.enterText(fields.at(1), 'C:/Games/AddedTitle');
      await tester.enterText(fields.at(2), 'start.exe');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final saved = await tester.runAsync(() => localDb.allGames());
      expect(saved, hasLength(1));
      expect(saved!.single.title, 'Added Title');
      expect(saved.single.executablePath, 'start.exe');
    });

    testWidgets('CoverPickerDialog switches between cover and hero slots and requires both ratings', (
      tester,
    ) async {
      final admin = _FakeAdminEndpoint(
        onExecute: (action, payload) async {
          if (action == 'previewCover') {
            return jsonEncode({
              'game': '555',
              'index': payload['index'],
              'count': 2,
              'available': true,
              'digest': 'digest-${payload['slot']}',
              'bytes': _pixelPngBase64,
              'standardOnly': false,
              'version': 'v-${payload['slot']}',
            });
          }
          if (action == 'saveCover') {
            return jsonEncode({'saved': true});
          }
          return jsonEncode({'ok': true});
        },
      );
      final connection = FakeLibraryConnection(
        online: true,
        client: _FullFakeClient(adminEndpoint: admin),
      );

      Future<void> waitForRatings() async {
        for (var i = 0; i < 60 && find.byType(ChoiceChip).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.byType(ChoiceChip), findsWidgets);
      }

      await tester.pumpWidget(
        _wrap(
          const Scaffold(
            body: CoverPickerDialog(entryId: 9, game: '555'),
          ),
          overrides: [connectionProvider.overrideWithValue(connection)],
        ),
      );
      await waitForRatings();

      expect(admin.commands.first.$1, 'previewCover');
      expect(admin.commands.first.$2['slot'], 'cover');

      // Switch to Hero slot.
      await tester.tap(find.text('Hero'));
      await tester.pump();
      await waitForRatings();
      expect(
        admin.commands.where((c) => c.$1 == 'previewCover').last.$2['slot'],
        'hero',
      );

      // Save must remain disabled until both Sexual and Violence ratings are chosen.
      FilledButton saveButton() => tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save Artwork'),
      );
      expect(saveButton().onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '0').first);
      await tester.pump();
      expect(saveButton().onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '1').last);
      await tester.pump();
      expect(saveButton().onPressed, isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Save Artwork'));
      await tester.pumpAndSettle();
      final saveCmd = admin.commands.firstWhere((c) => c.$1 == 'saveCover');
      expect(saveCmd.$2['slot'], 'hero');
      expect(saveCmd.$2['sexual'], 0);
      expect(saveCmd.$2['violence'], 1);
    });

    testWidgets(
      'AppShell on compact iOS wraps floating pill inside exactly one BackdropGroup',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(402, 874);
        addTearDown(tester.view.reset);

        final localDb = LocalWorkspaceDatabase.memory();
        addTearDown(localDb.close);

        await tester.pumpWidget(
          _wrap(
            AppShell(onDisconnect: () async {}),
            overrides: [
              hasServerConnectionProvider.overrideWithValue(false),
              isAdminProvider.overrideWithValue(false),
              isPrivateVaultProvider.overrideWithValue(false),
              optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
              gameRuntimeProvider.overrideWithValue(GameRuntime()),
              preferencesStoreProvider.overrideWithValue(localDb),
              initialPreferencesProvider.overrideWithValue(const Preferences()),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackdropGroup), findsOneWidget);
        expect(find.text('Library'), findsWidgets);
        expect(find.text('Downloads'), findsOneWidget);
        expect(find.text('Settings'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });
}
