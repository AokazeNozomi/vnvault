import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/auth/access.dart';
import 'package:vnvault_server/src/auth/http_auth.dart';
import 'package:vnvault_server/src/auth/oidc.dart';
import 'package:vnvault_server/src/auth/policy.dart';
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
      ({String owner, Set<String> groups}) check(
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
      fetchJson: (url, {form}) async {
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
      fetchJson: (_, {form}) async => throw StateError('offline'),
    );
    expect(await failing.logout(), isNull);

    final slow = Oidc(
      env,
      Uri.parse('https://books.example'),
      fetchJson: (_, {form}) =>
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
      fetchJson: (url, {form}) async {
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
}
