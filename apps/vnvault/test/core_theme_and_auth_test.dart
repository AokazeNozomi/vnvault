import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/external_links.dart';
import 'package:vnvault/core/shelf_entry.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/auth/auth_model.dart';
import 'package:vnvault/features/auth/session_token_store.dart';

class _MemoryTokenStore implements SessionTokenStore {
  final tokens = <String, String>{};
  Uri? lastOrigin;
  int deleteCount = 0;

  @override
  Future<String?> read(Uri origin) async => tokens[normalizeOriginKey(origin)];

  @override
  Future<void> write(Uri origin, String token) async {
    tokens[normalizeOriginKey(origin)] = token;
  }

  @override
  Future<void> delete(Uri origin) async {
    deleteCount++;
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

void main() {
  group('Neutral AppColors & buildAppTheme', () {
    test('dark and light themes expose all neutral tokens without neon accent', () {
      final dark = buildAppTheme(Brightness.dark);
      final light = buildAppTheme(Brightness.light);
      final darkColors = dark.extension<AppColors>()!;
      final lightColors = light.extension<AppColors>()!;

      expect(darkColors.canvas, const Color(0xFF0B0B0D));
      expect(darkColors.surface, const Color(0xFF131316));
      expect(darkColors.elevated, const Color(0xFF1A1A1F));
      expect(darkColors.ink, const Color(0xFFF4F4F6));
      expect(darkColors.primaryBg, const Color(0xFFF4F4F6));
      expect(darkColors.primaryFg, const Color(0xFF0B0B0D));
      expect(dark.scaffoldBackgroundColor, darkColors.canvas);

      expect(lightColors.canvas, const Color(0xFFF5F5F7));
      expect(lightColors.surface, const Color(0xFFFFFFFF));
      expect(lightColors.elevated, const Color(0xFFECECEF));
      expect(lightColors.ink, const Color(0xFF111114));
      expect(lightColors.primaryBg, const Color(0xFF111114));
      expect(lightColors.primaryFg, const Color(0xFFFFFFFF));
      expect(light.scaffoldBackgroundColor, lightColors.canvas);

      // Verify crisp contrast between ink and canvas in both palettes.
      expect(darkColors.ink.computeLuminance(), greaterThan(0.8));
      expect(darkColors.canvas.computeLuminance(), lessThan(0.01));
      expect(lightColors.canvas.computeLuminance(), greaterThan(0.85));
      expect(lightColors.ink.computeLuminance(), lessThan(0.02));
    });
  });

  group('ShelfEntry sealed union', () {
    test('exposes distinct keys, titles, and installed state', () {
      final entries = <ShelfEntry>[
        LocalShelfEntry(
          id: 7,
          title: 'Local VN',
          folderPath: 'C:/Local',
          executablePath: 'vn.exe',
          addedAt: DateTime.utc(2026),
        ),
        const ServerShelfEntry(
          entryId: 42,
          title: 'Server VN',
          folder: 'server-vn',
          installed: false,
          metadata: {},
        ),
        const StoreShelfEntry(
          storeId: 'steam',
          accountId: 'default',
          productId: '100',
          title: 'Store VN',
          owned: true,
          installed: true,
          hidden: false,
          snapshot: 'snap-1',
          metadata: {},
        ),
      ];

      expect(entries.map((e) => e.displayTitle), [
        'Local VN',
        'Server VN',
        'Store VN',
      ]);
      expect(entries.map((e) => e.key), [
        'local:7',
        'server:42',
        'store:steam:default:100',
      ]);
      expect(entries.map((e) => e.isInstalled), [true, false, true]);
    });
  });

  group('validateExternalHttpsUrl', () {
    test('accepts clean HTTPS URLs', () {
      final uri = validateExternalHttpsUrl('https://vndb.org/v17?foo=bar');
      expect(uri, isNotNull);
      expect(uri!.host, 'vndb.org');
    });

    test('rejects http, javascript, file, userinfo, control chars, backslash, and >2048 chars', () {
      expect(validateExternalHttpsUrl('http://example.com'), isNull);
      expect(validateExternalHttpsUrl('javascript:alert(1)'), isNull);
      expect(validateExternalHttpsUrl('file:///etc/passwd'), isNull);
      expect(validateExternalHttpsUrl('https://user:pass@example.com'), isNull);
      expect(validateExternalHttpsUrl('https://example.com/\nfoo'), isNull);
      expect(validateExternalHttpsUrl('https://example.com/foo bar'), isNull);
      expect(validateExternalHttpsUrl(r'https://example.com/a\b'), isNull);
      expect(
        validateExternalHttpsUrl('https://example.com/${'a' * 2048}'),
        isNull,
      );
      expect(validateExternalHttpsUrl('https://'), isNull);
    });
  });

  group('PKCE S256 generation', () {
    test('produces RFC-compliant 43-char verifier and S256 challenge', () {
      final pair = generatePkcePair(random: Random(42));
      expect(pair.verifier.length, 43);
      expect(pair.challenge.length, 43);
      expect(RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(pair.verifier), isTrue);
      expect(RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(pair.challenge), isTrue);
      expect(computeS256Challenge(pair.verifier), pair.challenge);
    });
  });

  group('AuthController', () {
    final origin = Uri.parse('https://library.example.org/');

    test('native pairing flow verifies capabilities, persists token, and self-revokes on disconnect', () async {
      final store = _MemoryTokenStore();
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        if (req.url.path == '/auth/device/start') {
          return http.Response(
            jsonEncode({
              'deviceCode': 'dev-1',
              'userCode': 'ABCD-2345',
              'verificationUri': 'https://library.example.org/?pair=1',
              'expiresIn': 300,
              'interval': 2,
            }),
            200,
          );
        }
        if (req.url.path == '/auth/device/poll') {
          return http.Response(
            jsonEncode({'status': 'approved', 'token': 'tok-secret'}),
            200,
          );
        }
        if (req.url.path == '/api/rpc/library/capabilities') {
          expect(req.headers['authorization'], 'Bearer tok-secret');
          return http.Response(
            jsonEncode(
              jsonEncode({
                'mode': 'oidc',
                'admin': true,
                'user': 'oidc:alice',
                'scopes': ['admin'],
              }),
            ),
            200,
          );
        }
        if (req.url.path == '/auth/device/logout') {
          expect(req.headers['authorization'], 'Bearer tok-secret');
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('', 404);
      });

      final controller = AuthController(
        tokenStore: store,
        httpClient: client,
        webOverride: false,
      );
      addTearDown(controller.dispose);

      final pairing = await controller.startDevicePairing(
        origin,
        deviceName: 'Deck',
      );
      expect(pairing, isNotNull);
      expect(pairing!.handoff, isFalse);
      expect(pairing.userCode, 'ABCD-2345');

      final ok = await controller.pollDevicePairing();
      expect(ok, isTrue);
      expect(controller.state.isConnected, isTrue);
      expect(controller.state.isAdmin, isTrue);
      expect(controller.state.token, 'tok-secret');
      expect(await store.read(origin), 'tok-secret');
      expect(await store.readLastOrigin(), origin);

      await controller.disconnect();
      expect(controller.state.isConnected, isFalse);
      expect(controller.state.token, isNull);
      expect(await store.read(origin), isNull);
      expect(await store.readLastOrigin(), isNull);
      expect(
        requests.any((r) => r.url.path == '/auth/device/logout'),
        isTrue,
      );
    });

    test('native pairing switches to handoff mode on 302 forward-auth redirect', () async {
      final store = _MemoryTokenStore();
      final client = MockClient((req) async {
        if (req.url.path == '/auth/device/start') {
          expect(req.followRedirects, isFalse);
          return http.Response('', 302, headers: {'location': 'https://auth.example.org'});
        }
        if (req.url.path == '/auth/device/poll') {
          final payload = jsonDecode(req.body) as Map<String, dynamic>;
          expect(payload['pairingCode'], 'WXYZ-2345');
          return http.Response(
            jsonEncode({'status': 'approved', 'token': 'handoff-tok'}),
            200,
          );
        }
        if (req.url.path == '/api/rpc/library/capabilities') {
          return http.Response(
            jsonEncode(jsonEncode({'mode': 'external', 'admin': false})),
            200,
          );
        }
        return http.Response('', 404);
      });

      final controller = AuthController(
        tokenStore: store,
        httpClient: client,
        webOverride: false,
      );
      addTearDown(controller.dispose);

      final pairing = await controller.startDevicePairing(
        origin,
        deviceName: 'Laptop',
      );
      expect(pairing, isNotNull);
      expect(pairing!.handoff, isTrue);
      expect(pairing.handoffUri, isNotNull);
      expect(pairing.handoffUri!.queryParameters['pair'], '1');
      expect(pairing.handoffUri!.queryParameters['handoff'], '1');
      expect(pairing.handoffUri!.queryParameters['deviceName'], 'Laptop');
      expect(
        pairing.handoffUri!.queryParameters['codeChallenge'],
        pairing.codeChallenge,
      );

      final done = await controller.completeHandoff('WXYZ-2345');
      expect(done, isTrue);
      expect(controller.state.isConnected, isTrue);
      expect(await store.read(origin), 'handoff-tok');
    });

    test('native password login persists token and verifies capabilities', () async {
      final store = _MemoryTokenStore();
      final client = MockClient((req) async {
        if (req.url.path == '/auth/device/login') {
          return http.Response(jsonEncode({'token': 'pw-tok'}), 200);
        }
        if (req.url.path == '/api/rpc/library/capabilities') {
          expect(req.headers['authorization'], 'Bearer pw-tok');
          return http.Response(
            jsonEncode(jsonEncode({'mode': 'local', 'admin': true})),
            200,
          );
        }
        return http.Response('', 404);
      });

      final controller = AuthController(
        tokenStore: store,
        httpClient: client,
        webOverride: false,
      );
      addTearDown(controller.dispose);

      final ok = await controller.signInWithPassword(
        origin,
        'admin',
        'super-secret-pass',
      );
      expect(ok, isTrue);
      expect(controller.state.isConnected, isTrue);
      expect(controller.state.isAdmin, isTrue);
      expect(await store.read(origin), 'pw-tok');
    });

    test('native startup 401 deletes only dead token and falls back gracefully', () async {
      final store = _MemoryTokenStore();
      await store.write(origin, 'expired-tok');
      await store.writeLastOrigin(origin);

      final client = MockClient((req) async {
        if (req.url.path == '/api/rpc/library/capabilities') {
          return http.Response('', 401);
        }
        return http.Response('', 404);
      });

      final controller = AuthController(
        tokenStore: store,
        httpClient: client,
        webOverride: false,
      );
      addTearDown(controller.dispose);

      await controller.restoreSession();
      expect(controller.state.isConnected, isFalse);
      expect(controller.state.token, isNull);
      expect(controller.state.error, isNull);
      expect(await store.read(origin), isNull);
      expect(store.deleteCount, 1);
      expect(await store.readLastOrigin(), origin);
    });

    test('web mode suppresses autoLogin when URL has ?error=...', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/auth/status') {
          return http.Response(
            jsonEncode({
              'mode': 'oidc',
              'authenticated': false,
              'autoLogin': true,
              'admin': false,
            }),
            200,
          );
        }
        return http.Response('', 404);
      });

      final controller = AuthController(
        httpClient: client,
        webOverride: true,
        baseUriOverride: Uri.parse('https://library.example.org/?error=oidc_denied'),
      );
      addTearDown(controller.dispose);

      expect(controller.state.autoLoginSuppressed, isTrue);
      expect(controller.state.error, 'oidc_denied');
      expect(controller.state.token, isNull);

      final status = await controller.refreshStatus();
      expect(status, isNotNull);
      expect(controller.state.autoLoginSuppressed, isTrue);
      expect(controller.state.isConnected, isFalse);
      expect(controller.state.token, isNull);
    });
  });
}
