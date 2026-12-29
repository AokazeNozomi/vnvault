import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:jose/jose.dart' show JsonWebKey;
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/auth/access.dart';
import 'package:vnvault_server/src/auth/http_auth.dart';
import 'package:vnvault_server/src/auth/oidc.dart';
import 'package:vnvault_server/src/auth/policy.dart';
import 'package:vnvault_server/src/auth/store.dart';
import 'package:vnvault_server/src/play/agent_budget.dart';

void main() {
  test('polling a host is independent of NAT and bulk save limits', () {
    final limits = RequestLimits();
    final host = AgentBudget();
    final other = AgentBudget();
    for (var i = 0; i < 1800; i++) {
      expect(limits.take('127.0.0.1', minute: 1), isTrue);
    }
    expect(limits.take('127.0.0.1', minute: 1), isFalse);
    for (var i = 0; i < 6000; i++) {
      expect(limits.take('127.0.0.1', artwork: true, minute: 1), isTrue);
    }
    expect(limits.take('127.0.0.1', artwork: true, minute: 1), isFalse);
    for (var i = 0; i < 12000; i++) {
      expect(limits.take('127.0.0.1', saves: true, minute: 1), isTrue);
      expect(host.take(transfer: true, minute: 1), isTrue);
    }
    expect(host.take(transfer: true, minute: 1), isFalse);
    for (var i = 0; i < 360; i++) {
      expect(host.take(transfer: false, minute: 1), isTrue);
    }
    expect(host.take(transfer: false, minute: 1), isFalse);
    expect(other.take(transfer: false, minute: 1), isTrue);
    expect(host.take(transfer: false, minute: 2), isTrue);
  });
  const web = {'PUBLIC_BASE_URL': 'https://books.example'};
  const key = '0123456789abcdef0123456789abcdef';
  const host = 'abcdef0123456789abcdef0123456789';
  test('Invalid proxy entries fail the whole configuration', () {
    for (final invalid in [
      '',
      'bad',
      '127.0.0.1,',
      '10.0.0.1/0',
      '::/0',
      '127.0.0.1/33',
      '::1/129',
      '127.0.0.1/8/9',
      '10.1.0.1,not-an-ip',
    ]) {
      expect(() => ProxyTrust(invalid), throwsStateError, reason: invalid);
    }
    expect(
      () => LibraryAccess.fromEnvironment({...web, 'AUTH_MODE': 'external'}),
      throwsStateError,
    );
    expect(ProxyTrust(null).configured, isFalse);
  });
  test('Forwarded headers have no authority beyond the last untrusted hop', () {
    final trust = ProxyTrust('10.0.0.0/24,2001:db8::/48');
    expect(trust.trusts('::ffff:10.0.0.1'), isTrue);
    expect(trust.trusts('10.0.1.1'), isFalse);
    expect(
      trust.client('::ffff:10.0.0.1', [
        '203.0.113.1,192.0.2.1',
        '10.0.0.2,2001:db8::1',
      ]),
      '192.0.2.1',
    );
    expect(trust.client('192.0.2.2', ['10.0.0.1']), '192.0.2.2');
    expect(() => trust.client('10.0.0.2', ['bad']), throwsFormatException);
    expect(
      () => trust.client('10.0.0.2', List.filled(33, '10.0.0.1')),
      throwsFormatException,
    );
  });
  test('Limits share IPv6 /64 and v4-mapped addresses with independent login budget', () {
    expect(rateBucket('::ffff:10.0.0.1'), '10.0.0.1');
    expect(rateBucket('2001:db8::3'), rateBucket('2001:db8::abcd'));
    final limits = RequestLimits(capacity: 2);
    for (var i = 0; i < 10; i++) {
      expect(limits.take('2001:db8::3', login: true, minute: 1), isTrue);
    }
    expect(limits.take('2001:db8::abcd', login: true, minute: 1), isFalse);
    expect(limits.take('2001:db8::abcd', minute: 1), isTrue);
    expect(limits.take('2001:db8::abcd', login: true, minute: 2), isTrue);
  });
  test(
    'File budgets accommodate unpacked games and evict the oldest bucket',
    () {
      final limits = RequestLimits(capacity: 2);
      for (var i = 0; i < 1800; i++) {
        expect(limits.take('127.0.0.1', minute: 1), isTrue);
      }
      expect(limits.take('127.0.0.1', minute: 1), isFalse);
      for (var i = 0; i < 5000; i++) {
        expect(limits.take('127.0.0.1', files: true, minute: 1), isTrue);
      }
      expect(limits.take('127.0.0.2', minute: 1), isTrue);
      expect(limits.take('127.0.0.1', minute: 1), isTrue);
    },
  );
  test('Only secure origins and loopback development origins are accepted', () {
    for (final bad in [
      '',
      '///host',
      'http://book.test',
      'https://user@books.example',
      'https://books.example:0',
      'https://books.example/foo',
      'https://books.example/?',
      'https://books.example/#x',
      r'https://books.example\evil',
    ]) {
      expect(() => canonicalOrigin(bad), throwsStateError, reason: bad);
    }
    expect(
      canonicalOrigin('https://books.example:443/').origin,
      web['PUBLIC_BASE_URL'],
    );
    expect(
      canonicalOrigin('http://localhost:8082').origin,
      'http://localhost:8082',
    );
  });
  test('Operator and player credentials have disjoint scopes', () {
    final access = LibraryAccess.fromEnvironment({
      'API_KEY': key,
      'HOST_AGENT_KEY': host,
      'API_KEY_SCOPES': 'admin',
    });
    expect(access.browserEnabled, isFalse);
    expect(
      access.check(key)!.scopes.map((scope) => scope.name),
      unorderedEquals([
        'admin',
        'library.read',
        'library.download',
        'sessions.control',
        'saves.write',
      ]),
    );
    expect(access.check(host)!.scopes, {const Scope('host.agent')});
    expect(access.check('malformed'), isNull);
    expect(
      () => LibraryAccess.fromEnvironment({
        'API_KEY': key,
        'HOST_AGENT_KEY': key,
      }),
      throwsStateError,
    );
    expect(
      () => LibraryAccess.fromEnvironment({
        'API_KEY': key,
        'API_KEY_SCOPES': 'admin,host.agent',
      }),
      throwsStateError,
    );
    expect(
      () => LibraryAccess.fromEnvironment({...web, 'AUTH_MODE': 'bad'}),
      throwsStateError,
    );
    expect(
      () => LibraryAccess.fromEnvironment({...web, 'AUTH_MODE': 'oidc'}),
      throwsStateError,
    );
  });
  test('OIDC grants and pending sign-in use the active trust policy', () {
    const base = {
      ...web,
      'AUTH_MODE': 'oidc',
      'OIDC_ISSUER': 'https://issuer.example',
      'OIDC_CLIENT_ID': 'fixture',
      'OIDC_CLIENT_SECRET': 'secret',
      'OIDC_ADMIN_GROUPS': 'admins, staff',
      'OIDC_ALLOWED_GROUPS': 'users',
    };
    String policy(Map<String, String> changes) =>
        LibraryAccess.fromEnvironment({...base, ...changes}).policyId;
    final current = policy({});
    for (final change in [
      {'PUBLIC_BASE_URL': 'https://other.example'},
      {'TRUSTED_PROXIES': '127.0.0.1'},
      {'OIDC_CLIENT_ID': 'other'},
      {'OIDC_ISSUER': 'https://other.example'},
      {'OIDC_ADMIN_GROUPS': 'staff'},
      {'OIDC_ALLOWED_GROUPS': 'employees'},
      {'OIDC_CLIENT_AUTH_METHOD': 'client_secret_post'},
    ]) {
      expect(policy(change), isNot(current), reason: change.toString());
    }
    expect(policy({'OIDC_ADMIN_GROUPS': 'staff,admins'}), current);
    expect(current, isNot(contains('secret')));
  });
  test('External grants are bound to each proxy and group policy', () {
    const base = {
      ...web,
      'AUTH_MODE': 'external',
      'TRUSTED_PROXIES': '10.0.0.0/24,::1',
      'EXTERNAL_ADMIN_GROUPS': 'admins',
      'EXTERNAL_ALLOWED_GROUPS': 'users',
    };
    String policy(Map<String, String> changes) =>
        LibraryAccess.fromEnvironment({...base, ...changes}).policyId;
    final current = policy({});
    expect(policy({'TRUSTED_PROXIES': '::1, 10.0.0.0/24'}), current);
    for (final change in [
      {'TRUSTED_PROXIES': '::1'},
      {'EXTERNAL_ADMIN_GROUPS': 'staff'},
      {'EXTERNAL_ALLOWED_GROUPS': 'members'},
      {'PUBLIC_BASE_URL': 'https://other.example'},
    ]) {
      expect(policy(change), isNot(current), reason: change.toString());
    }
  });
  test(
    'OIDC claims bind the issuer, nonce, audience and token, and expire',
    () {
      const issuer = 'https://issuer.example';
      const signed = {
        'iss': issuer,
        'sub': 'subject',
        'aud': 'client',
        'nonce': 'expected',
        'iat': 900,
        'exp': 1100,
        'groups': ['staff'],
      };
      const accessToken = 'access-token';
      final atHash = base64Url
          .encode(sha256.convert(utf8.encode(accessToken)).bytes.sublist(0, 16))
          .replaceAll('=', '');
      ({String owner, Set<String> groups, String? displayName}) check(
        Map<String, Object?> changes,
      ) => validateClaims(
        {...signed, ...changes},
        issuer: issuer,
        client: 'client',
        nonce: 'expected',
        accessToken: accessToken,
        now: 1000,
      );
      final identity = check({'at_hash': atHash});
      expect(identity.groups, {'staff'});
      expect(identity.owner, startsWith('oidc:'));
      expect(identity.owner, isNot(contains('subject')));
      expect(
        check({
          'aud': ['client', 'other'],
          'azp': 'client',
        }).owner,
        identity.owner,
      );
      expect(
        validateClaims(
          signed,
          issuer: issuer,
          client: 'client',
          nonce: 'expected',
          accessToken: null,
          now: 1000,
        ).owner,
        identity.owner,
      );
      expect(
        () => validateClaims(
          {...signed, 'at_hash': atHash},
          issuer: issuer,
          client: 'client',
          nonce: 'expected',
          accessToken: null,
          now: 1000,
        ),
        throwsFormatException,
      );
      for (final changes in <Map<String, Object?>>[
        {'iss': 'https://other.example'},
        {'sub': ''},
        {'sub': null},
        {'nonce': 'other'},
        {'aud': 'another'},
        {
          'aud': ['client', 'another'],
        },
        {'azp': 'other'},
        {'exp': 1000},
        {'iat': null},
        {'iat': 1031},
        {'iat': 669},
        {'nbf': 1031},
        {'at_hash': 'unbound'},
      ]) {
        expect(
          () => check(changes),
          throwsFormatException,
          reason: changes.toString(),
        );
      }
    },
  );

  test('OIDC logout discovers end_session_endpoint after restart and falls back safely', () async {
    const env = {
      'OIDC_ISSUER': 'https://issuer.example',
      'OIDC_CLIENT_ID': 'fixture',
      'OIDC_CLIENT_SECRET': 'secret',
    };
    var calls = 0;
    final oidc = Oidc(
      env,
      Uri.parse('https://books.example'),
      fetchJson: (url, {form, bearer}) async {
        calls++;
        expect(
          url.toString(),
          'https://issuer.example/.well-known/openid-configuration',
        );
        return {
          'issuer': 'https://issuer.example',
          'authorization_endpoint': 'https://issuer.example/authorize',
          'token_endpoint': 'https://issuer.example/token',
          'jwks_uri': 'https://issuer.example/jwks',
          'end_session_endpoint': 'https://issuer.example/logout',
        };
      },
    );
    final redirect = await oidc.logout();
    expect(calls, 1);
    expect(redirect, isNotNull);
    expect(redirect!.path, '/logout');
    expect(redirect.queryParameters['client_id'], 'fixture');
    expect(
      redirect.queryParameters['post_logout_redirect_uri'],
      'https://books.example/',
    );

    final failing = Oidc(
      env,
      Uri.parse('https://books.example'),
      fetchJson: (_, {form, bearer}) async => throw StateError('offline'),
    );
    expect(await failing.logout(), isNull);

    final slow = Oidc(
      env,
      Uri.parse('https://books.example'),
      fetchJson: (_, {form, bearer}) =>
          Future.delayed(const Duration(seconds: 10), () => {}),
    );
    expect(
      await slow.logout(discoveryTimeout: const Duration(milliseconds: 20)),
      isNull,
    );
  });

  test('OIDC coalesces concurrent discovery and JWKS fetches', () async {
    const env = {
      'OIDC_ISSUER': 'https://issuer.example',
      'OIDC_CLIENT_ID': 'fixture',
      'OIDC_CLIENT_SECRET': 'secret',
    };
    var discoveryCalls = 0;
    final discoveryGate = Completer<void>();
    final oidc = Oidc(
      env,
      Uri.parse('https://books.example'),
      fetchJson: (url, {form, bearer}) async {
        discoveryCalls++;
        await discoveryGate.future;
        return {
          'issuer': 'https://issuer.example',
          'authorization_endpoint': 'https://issuer.example/authorize',
          'token_endpoint': 'https://issuer.example/token',
          'jwks_uri': 'https://issuer.example/jwks',
          'end_session_endpoint': 'https://issuer.example/logout',
        };
      },
    );
    final first = oidc.logout();
    final second = oidc.logout();
    discoveryGate.complete();
    final results = await Future.wait([first, second]);
    expect(discoveryCalls, 1);
    expect(results.first?.path, '/logout');
    expect(results.last?.path, '/logout');
  });

  test('OIDC env config parses provider name, scopes, and local fallback', () async {
    const base = {
      ...web,
      'AUTH_MODE': 'oidc',
      'OIDC_ISSUER': 'https://issuer.example',
      'OIDC_CLIENT_ID': 'fixture',
      'OIDC_CLIENT_SECRET': 'secret',
    };
    final defaults = LibraryAccess.fromEnvironment(base);
    expect(defaults.providerName, 'SSO');
    expect(defaults.allowLocalFallback, isFalse);
    expect(defaults.oidc!.scopes, ['openid', 'profile', 'groups']);

    final custom = LibraryAccess.fromEnvironment({
      ...base,
      'OIDC_PROVIDER_NAME': '  Authelia\r\n ',
      'OIDC_SCOPES': 'profile email groups profile',
      'OIDC_ALLOW_LOCAL_FALLBACK': 'true',
    });
    expect(custom.providerName, 'Authelia');
    expect(custom.allowLocalFallback, isTrue);
    expect(custom.oidc!.scopes, ['openid', 'profile', 'email', 'groups']);
    // Toggling fallback or provider display name does not invalidate OIDC policy.
    expect(custom.policyId, defaults.policyId);

    final local = LibraryAccess.fromEnvironment({...web, 'AUTH_MODE': 'local'});
    expect(local.allowLocalFallback, isTrue);
    expect(local.providerName, isNull);

    final external = LibraryAccess.fromEnvironment({
      ...web,
      'AUTH_MODE': 'external',
      'TRUSTED_PROXIES': '127.0.0.1',
    });
    expect(external.allowLocalFallback, isFalse);
    expect(external.providerName, isNull);

    expect(
      () => Oidc(
        {...base, 'OIDC_PROVIDER_NAME': 'a' * 65},
        Uri.parse('https://books.example'),
      ),
      throwsStateError,
    );
    expect(
      () => Oidc(
        {...base, 'OIDC_SCOPES': '   '},
        Uri.parse('https://books.example'),
      ),
      throwsStateError,
    );
    expect(
      () => Oidc(
        {...base, 'OIDC_SCOPES': 'openid bad"scope'},
        Uri.parse('https://books.example'),
      ),
      throwsStateError,
    );

    final customOidc = Oidc(
      {...base, 'OIDC_SCOPES': 'email groups'},
      Uri.parse('https://books.example'),
      fetchJson: (url, {form, bearer}) async => {
        'issuer': 'https://issuer.example',
        'authorization_endpoint': 'https://issuer.example/authorize',
        'token_endpoint': 'https://issuer.example/token',
        'jwks_uri': 'https://issuer.example/jwks',
      },
    );
    final authUrl = await customOidc.start(_MemoryOidcStateStore(), 'binding');
    expect(authUrl.queryParameters['scope'], 'openid email groups');
  });

  test('validateClaims matches at_hash digest and width to algorithm', () {
    const issuer = 'https://issuer.example';
    const accessToken = 'access-token-value';
    String hashFor(Hash digest, int width) => base64Url
        .encode(digest.convert(utf8.encode(accessToken)).bytes.sublist(0, width))
        .replaceAll('=', '');
    for (final (alg, digest, width) in [
      ('RS256', sha256, 16),
      ('PS256', sha256, 16),
      ('ES256', sha256, 16),
      ('RS384', sha384, 24),
      ('PS384', sha384, 24),
      ('ES384', sha384, 24),
      ('RS512', sha512, 32),
      ('PS512', sha512, 32),
      ('ES512', sha512, 32),
    ]) {
      final claims = {
        'iss': issuer,
        'sub': 'subject',
        'aud': 'client',
        'nonce': 'expected',
        'iat': 900,
        'exp': 1100,
        'at_hash': hashFor(digest, width),
      };
      final identity = validateClaims(
        claims,
        issuer: issuer,
        client: 'client',
        nonce: 'expected',
        accessToken: accessToken,
        algorithm: alg,
        now: 1000,
      );
      expect(identity.owner, startsWith('oidc:'), reason: alg);

      final wrongWidth = hashFor(digest, width == 16 ? 24 : 16);
      expect(
        () => validateClaims(
          {...claims, 'at_hash': wrongWidth},
          issuer: issuer,
          client: 'client',
          nonce: 'expected',
          accessToken: accessToken,
          algorithm: alg,
          now: 1000,
        ),
        throwsFormatException,
        reason: '$alg should reject wrong width',
      );
    }
    expect(
      () => validateClaims(
        {
          'iss': issuer,
          'sub': 'subject',
          'aud': 'client',
          'nonce': 'expected',
          'iat': 900,
          'exp': 1100,
          'at_hash': hashFor(sha256, 16),
        },
        issuer: issuer,
        client: 'client',
        nonce: 'expected',
        accessToken: accessToken,
        algorithm: 'EdDSA',
        now: 1000,
      ),
      throwsFormatException,
    );
  });

  test('identityScopes matches group names case-insensitively', () {
    final reader = identityScopes(
      {'Players'},
      {'players'},
      {'Admins'},
    );
    expect(reader, isNot(contains('admin')));
    expect(reader, contains('library.read'));

    final admin = identityScopes(
      {'ADMINS'},
      {'players', 'admins'},
      {'admins'},
    );
    expect(admin, contains('admin'));

    expect(
      () => identityScopes({'guests'}, {'Players'}, {'Admins'}),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 403)),
    );
  });

  test('OIDC complete supports RS384, PS256, ES256 and rejects EdDSA/none/HS256 and mismatched JWK', () async {
    const issuer = 'https://issuer.example';
    const env = {
      'OIDC_ISSUER': issuer,
      'OIDC_CLIENT_ID': 'fixture',
      'OIDC_CLIENT_SECRET': 'secret',
    };
    String b64u(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
    String jsonB64u(Object value) => b64u(utf8.encode(jsonEncode(value)));

    final rsaBase = JsonWebKey.generate('RS256');
    final rsaKey = JsonWebKey.fromJson(
      Map<String, dynamic>.from(rsaBase.toJson())..remove('alg'),
    );
    final ecKey = JsonWebKey.generate('ES256');

    Future<
      ({
        String owner,
        Set<String> groups,
        String? displayName,
        String? returnQuery,
      })
    >
    runCase({
      required String headerAlg,
      required JsonWebKey signingKey,
      required Map<String, dynamic> jwk,
      String signAlg = '',
      bool omitGroups = false,
      Map<String, dynamic>? userInfoResponse,
      bool failUserInfo = false,
      String? accessToken = 'tok-123',
      String? expectedAtHash,
      String? returnQuery,
    }) async {
      final stateStore = _MemoryOidcStateStore();
      var capturedBearer = '';
      var userInfoCalls = 0;
      late String savedNonce;
      final oidc = Oidc(
        env,
        Uri.parse('https://books.example'),
        fetchJson: (url, {form, bearer}) async {
          switch (url.path) {
            case '/.well-known/openid-configuration':
              return {
                'issuer': issuer,
                'authorization_endpoint': '$issuer/authorize',
                'token_endpoint': '$issuer/token',
                'jwks_uri': '$issuer/jwks',
                if (userInfoResponse != null || failUserInfo)
                  'userinfo_endpoint': '$issuer/userinfo',
              };
            case '/jwks':
              return {
                'keys': [jwk],
              };
            case '/token':
              final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              final header = jsonB64u({'kid': 'k1', 'alg': headerAlg});
              final payload = jsonB64u({
                'iss': issuer,
                'sub': 'user-1',
                'aud': 'fixture',
                'iat': now,
                'exp': now + 300,
                'nonce': savedNonce,
                if (!omitGroups) 'groups': ['Operators'],
                'at_hash': ?expectedAtHash,
              });
              final body = '$header.$payload';
              final sig = headerAlg == 'none'
                  ? ''
                  : b64u(
                      signingKey.sign(
                        ascii.encode(body),
                        algorithm: signAlg.isEmpty ? headerAlg : signAlg,
                      ),
                    );
              return {
                'id_token': '$body.$sig',
                'access_token': ?accessToken,
              };
            case '/userinfo':
              userInfoCalls++;
              capturedBearer = bearer ?? '';
              if (failUserInfo) throw const AuthReject(502);
              return userInfoResponse!;
            default:
              throw StateError('Unexpected URL: $url');
          }
        },
      );
      final authUri = await oidc.start(
        stateStore,
        'bind-1',
        returnQuery: returnQuery,
      );
      savedNonce = authUri.queryParameters['nonce']!;
      final result = await oidc.complete(stateStore, 'bind-1', {
        'state': [authUri.queryParameters['state']!],
        'code': ['code-1'],
      });
      if (userInfoResponse != null && omitGroups) {
        expect(userInfoCalls, 1);
        expect(capturedBearer, accessToken);
      }
      return result;
    }

    Map<String, dynamic> rsaPublicJwk(String alg) => {
      'kid': 'k1',
      'kty': 'RSA',
      'use': 'sig',
      'alg': alg,
      'key_ops': ['verify'],
      'n': rsaKey['n'],
      'e': rsaKey['e'],
    };

    Map<String, dynamic> ecPublicJwk(String crv, String alg) => {
      'kid': 'k1',
      'kty': 'EC',
      'crv': crv,
      'use': 'sig',
      'alg': alg,
      'key_ops': ['verify'],
      'x': ecKey['x'],
      'y': ecKey['y'],
    };

    final atHash384 = b64u(
      sha384.convert(utf8.encode('tok-123')).bytes.sublist(0, 24),
    );
    final rs384 = await runCase(
      headerAlg: 'RS384',
      signingKey: rsaKey,
      jwk: rsaPublicJwk('RS384'),
      expectedAtHash: atHash384,
    );
    expect(rs384.groups, {'Operators'});

    final atHash256 = b64u(
      sha256.convert(utf8.encode('tok-123')).bytes.sublist(0, 16),
    );
    final ps256 = await runCase(
      headerAlg: 'PS256',
      signingKey: rsaKey,
      jwk: rsaPublicJwk('PS256'),
      expectedAtHash: atHash256,
    );
    expect(ps256.groups, {'Operators'});

    final es256 = await runCase(
      headerAlg: 'ES256',
      signingKey: ecKey,
      jwk: ecPublicJwk('P-256', 'ES256'),
      expectedAtHash: atHash256,
    );
    expect(es256.groups, {'Operators'});

    // Reject unsupported algorithms.
    for (final badAlg in ['EdDSA', 'none', 'HS256']) {
      await expectLater(
        runCase(
          headerAlg: badAlg,
          signingKey: rsaKey,
          signAlg: 'RS256',
          jwk: rsaPublicJwk('RS256'),
        ),
        throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
        reason: badAlg,
      );
    }

    // Reject mismatched JWK crv or alg.
    await expectLater(
      runCase(
        headerAlg: 'ES256',
        signingKey: ecKey,
        jwk: ecPublicJwk('P-384', 'ES256'),
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );
    await expectLater(
      runCase(
        headerAlg: 'RS384',
        signingKey: rsaKey,
        jwk: rsaPublicJwk('RS256'),
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );

    // UserInfo fallback when groups missing.
    final fromUserInfo = await runCase(
      headerAlg: 'RS256',
      signingKey: rsaKey,
      jwk: rsaPublicJwk('RS256'),
      omitGroups: true,
      userInfoResponse: {
        'sub': 'user-1',
        'groups': ['Readers'],
      },
    );
    expect(fromUserInfo.groups, {'Readers'});

    // UserInfo sub mismatch -> 401.
    await expectLater(
      runCase(
        headerAlg: 'RS256',
        signingKey: rsaKey,
        jwk: rsaPublicJwk('RS256'),
        omitGroups: true,
        userInfoResponse: {
          'sub': 'different-user',
          'groups': ['Admins'],
        },
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );

    // UserInfo error -> 502.
    await expectLater(
      runCase(
        headerAlg: 'RS256',
        signingKey: rsaKey,
        jwk: rsaPublicJwk('RS256'),
        omitGroups: true,
        failUserInfo: true,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 502)),
    );

    // Preserves sanitized pairing returnQuery across start -> complete.
    final withReturn = await runCase(
      headerAlg: 'RS256',
      signingKey: rsaKey,
      jwk: rsaPublicJwk('RS256'),
      returnQuery: 'pair=1&handoff=1&deviceName=Steam+Deck',
    );
    expect(withReturn.returnQuery, 'pair=1&handoff=1&deviceName=Steam+Deck');
    expect(rs384.returnQuery, isNull);
  });

  test('sanitizePairingReturnQuery allow-lists valid pairing params only', () {
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode('a' * 43)).bytes)
        .replaceAll('=', '');

    expect(sanitizePairingReturnQuery({}), isNull);
    expect(
      sanitizePairingReturnQuery({
        'pair': ['0'],
        'next': ['https://evil.example'],
      }),
      isNull,
    );
    expect(
      sanitizePairingReturnQuery({
        'pair': ['1', '1'],
        'handoff': ['1'],
      }),
      isNull,
    );
    expect(
      sanitizePairingReturnQuery({
        'next': ['//evil.example'],
        'redirect': ['https://evil.example'],
      }),
      isNull,
    );

    final sanitized = sanitizePairingReturnQuery({
      'pair': ['1'],
      'handoff': ['1'],
      'deviceName': ['  Steam Deck  '],
      'codeChallenge': [challenge],
      'userCode': ['ab23 cd45'],
      'next': ['https://evil.example'],
      'error': ['oidc_failed'],
    });
    expect(sanitized, isNotNull);
    final parsed = Uri(query: sanitized!).queryParameters;
    expect(parsed, {
      'pair': '1',
      'handoff': '1',
      'deviceName': 'Steam Deck',
      'codeChallenge': challenge,
      'userCode': 'AB23-CD45',
    });

    final droppedInvalid = sanitizePairingReturnQuery({
      'pair': ['1'],
      'handoff': ['true'],
      'deviceName': ['bad\nname'],
      'codeChallenge': ['too-short'],
      'userCode': ['0000-0000'],
      'extra': ['ignored'],
    });
    expect(droppedInvalid, 'pair=1');
  });

  test('validateClaims extracts displayName and Oidc.complete falls back to userinfo when displayName missing', () async {
    const issuer = 'https://issuer.example';
    Map<String, dynamic> base(Map<String, Object?> extra) => {
      'iss': issuer,
      'sub': 'subject-1',
      'aud': 'client',
      'nonce': 'n1',
      'iat': 900,
      'exp': 1100,
      ...extra,
    };
    expect(
      validateClaims(
        base({
          'preferred_username': '  alice\r\n ',
          'name': 'Alice Example',
          'email': 'alice@example.org',
        }),
        issuer: issuer,
        client: 'client',
        nonce: 'n1',
        accessToken: null,
        now: 1000,
      ).displayName,
      'alice',
    );
    expect(
      validateClaims(
        base({'name': 'Alice Example', 'email': 'alice@example.org'}),
        issuer: issuer,
        client: 'client',
        nonce: 'n1',
        accessToken: null,
        now: 1000,
      ).displayName,
      'Alice Example',
    );
    expect(
      validateClaims(
        base({'email': 'a' * 80}),
        issuer: issuer,
        client: 'client',
        nonce: 'n1',
        accessToken: null,
        now: 1000,
      ).displayName,
      'a' * 64,
    );
    expect(
      validateClaims(
        base({}),
        issuer: issuer,
        client: 'client',
        nonce: 'n1',
        accessToken: null,
        now: 1000,
      ).displayName,
      isNull,
    );

    String b64u(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
    String jsonB64u(Object value) => b64u(utf8.encode(jsonEncode(value)));
    final rsaBase = JsonWebKey.generate('RS256');
    final rsaKey = JsonWebKey.fromJson(
      Map<String, dynamic>.from(rsaBase.toJson())..remove('alg'),
    );
    final jwk = {
      'kid': 'k1',
      'kty': 'RSA',
      'use': 'sig',
      'alg': 'RS256',
      'key_ops': ['verify'],
      'n': rsaKey['n'],
      'e': rsaKey['e'],
    };
    final stateStore = _MemoryOidcStateStore();
    var userInfoCalls = 0;
    late String savedNonce;
    final oidc = Oidc(
      const {
        'OIDC_ISSUER': issuer,
        'OIDC_CLIENT_ID': 'fixture',
        'OIDC_CLIENT_SECRET': 'secret',
      },
      Uri.parse('https://books.example'),
      fetchJson: (url, {form, bearer}) async {
        switch (url.path) {
          case '/.well-known/openid-configuration':
            return {
              'issuer': issuer,
              'authorization_endpoint': '$issuer/authorize',
              'token_endpoint': '$issuer/token',
              'jwks_uri': '$issuer/jwks',
              'userinfo_endpoint': '$issuer/userinfo',
            };
          case '/jwks':
            return {'keys': [jwk]};
          case '/token':
            final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
            final header = jsonB64u({'kid': 'k1', 'alg': 'RS256'});
            final payload = jsonB64u({
              'iss': issuer,
              'sub': 'user-1',
              'aud': 'fixture',
              'iat': now,
              'exp': now + 300,
              'nonce': savedNonce,
              'groups': ['admins'],
            });
            final body = '$header.$payload';
            final sig = b64u(
              rsaKey.sign(ascii.encode(body), algorithm: 'RS256'),
            );
            return {'id_token': '$body.$sig', 'access_token': 'tok-123'};
          case '/userinfo':
            userInfoCalls++;
            return {'sub': 'user-1', 'preferred_username': 'boolean'};
          default:
            throw StateError('Unexpected URL: $url');
        }
      },
    );
    final authUri = await oidc.start(stateStore, 'bind-1');
    savedNonce = authUri.queryParameters['nonce']!;
    final result = await oidc.complete(stateStore, 'bind-1', {
      'state': [authUri.queryParameters['state']!],
      'code': ['code-1'],
    });
    expect(userInfoCalls, 1);
    expect(result.groups, {'admins'});
    expect(result.displayName, 'boolean');
  });
}

class _MemoryOidcStateStore implements OidcStateStore {
  final _states = <String, Map<String, dynamic>>{};

  @override
  Future<void> saveState(
    String state,
    String browser,
    String verifier,
    String nonce, {
    String? returnQuery,
  }) async {
    _states['$state:$browser'] = {
      'verifier': verifier,
      'nonce': nonce,
      'return_query': returnQuery,
    };
  }

  @override
  Future<Map<String, dynamic>> takeState(String state, String browser) async {
    final removed = _states.remove('$state:$browser');
    if (removed == null) throw const AuthReject(401);
    return removed;
  }
}
