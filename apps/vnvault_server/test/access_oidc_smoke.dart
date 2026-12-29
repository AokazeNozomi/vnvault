import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jose/jose.dart' show JsonWebKey;
import 'package:serverpod/serverpod.dart' show QueryParameters, Serverpod;
import 'package:vnvault_server/src/auth/access.dart';

import '../bin/main.dart' as app;

// The fixture and the application share a disposable process. The certificate
// is trusted only by this process. No system trust store is modified.
const _issuer = 'https://127.0.0.1:8443';
const _origin = 'http://localhost:8082';
String _encoded(List<int> data) => base64Url.encode(data).replaceAll('=', '');
String _json(Object value) => _encoded(utf8.encode(jsonEncode(value)));

void _require(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

// A Docker clock correction between issuance and discovery can move the
// clock backwards. Only the disposable certificate needs this margin.
Future<List<String>> _certificateStart() async {
  final help = await Process.run('openssl', ['req', '-help']);
  // Older OpenSSL versions support -addext but lack -not_before.
  if (!'${help.stdout}\n${help.stderr}'.contains('-not_before')) return [];
  final start = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
  final seconds = start.toIso8601String().split('.').first;
  final stamp = seconds.replaceAll(RegExp('[-:T]'), '');
  return ['-not_before', '${stamp}Z'];
}

Future<void> main() async {
  const config = {
    'PUBLIC_BASE_URL': _origin,
    'AUTH_MODE': 'oidc',
    'OIDC_CLIENT_ID': 'fixture',
    'OIDC_CLIENT_SECRET': 'fixture',
    'OIDC_ADMIN_GROUPS': 'operators',
    'OIDC_ALLOWED_GROUPS': 'operators',
    'OIDC_ISSUER': _issuer,
  };
  for (final entry in config.entries) {
    _require(
      Platform.environment[entry.key] == entry.value,
      'Unexpected ${entry.key}',
    );
  }
  final root = await Directory.systemTemp.createTemp('vv-auth-check-');
  final certificate = '${root.path}/fixture.crt';
  final privateKey = '${root.path}/fixture.key';
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  HttpServer? provider;
  var running = false;
  try {
    final result = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      privateKey,
      '-out',
      certificate,
      ...await _certificateStart(),
      '-days',
      '1',
      '-subj',
      '/CN=127.0.0.1',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
    ]);
    _require(result.exitCode == 0, 'Unable to create a test certificate');
    SecurityContext.defaultContext.setTrustedCertificates(certificate);
    final context = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(privateKey);
    final key = JsonWebKey.fromPem(await File(privateKey).readAsString());
    provider = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      8443,
      context,
    );
    var nonce = '', challenge = '';
    var exchanges = 0;
    provider.listen((request) async {
      try {
        final Map<String, Object?> reply;
        switch (request.uri.path) {
          case '/.well-known/openid-configuration':
            reply = {
              'issuer': _issuer,
              'authorization_endpoint': '$_issuer/start',
              'token_endpoint': '$_issuer/token',
              'jwks_uri': '$_issuer/keys',
              'end_session_endpoint': '$_issuer/end',
            };
          case '/keys':
            reply = {
              'keys': [
                {
                  'use': 'sig',
                  'key_ops': ['verify'],
                  'alg': 'RS256',
                  'kid': 'fixture',
                  'kty': 'RSA',
                  'e': key['e'],
                  'n': key['n'],
                },
              ],
            };
          case '/token':
            exchanges++;
            final form = Uri.splitQueryString(
              await request.cast<List<int>>().transform(utf8.decoder).join(),
            );
            final basic =
                'Basic ${base64.encode(utf8.encode('fixture:fixture'))}';
            _require(
              request.headers.value('authorization') == basic,
              'Missing client auth',
            );
            _require(
              form['redirect_uri'] == '$_origin/auth/oidc/callback',
              'Wrong callback',
            );
            _require(
              _encoded(
                    sha256.convert(ascii.encode(form['code_verifier']!)).bytes,
                  ) ==
                  challenge,
              'Invalid verifier',
            );
            final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
            final header = _json({'kid': 'fixture', 'alg': 'RS256'});
            final payload = _json({
              'iss': _issuer,
              'sub': 'user',
              'aud': 'fixture',
              'iat': now,
              'exp': now + 300,
              'nonce': form['code'] == 'wrong-nonce' ? 'wrong' : nonce,
              'preferred_username': 'smoke-oidc-user',
              'groups': [if (form['code'] != 'no-group') 'operators'],
            });
            final body = '$header.$payload';
            final signature = _encoded(
              key.sign(ascii.encode(body), algorithm: 'RS256'),
            );
            reply = {'id_token': '$body.$signature', 'access_token': 'fixture'};
          default:
            request.response.statusCode = 404;
            return;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(reply));
      } finally {
        await request.response.close();
      }
    });
    await app.main(['--apply-migrations']);
    running = true;
    Future<HttpClientResponse> get(
      String path,
      int status, {
      Cookie? cookie,
    }) async {
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:8082$path'),
      );
      request.followRedirects = false;
      if (cookie != null) request.cookies.add(cookie);
      final response = await request.close();
      _require(
        response.statusCode == status,
        '${request.uri.path} expected $status, got ${response.statusCode}',
      );
      return response;
    }

    for (final code in ['access-denied', 'wrong-nonce', 'no-group', 'valid']) {
      final start = await get('/auth/oidc/login', 303);
      await start.drain<void>();
      final binding = start.cookies.single;
      _require(
        binding.httpOnly && binding.name == 'vnvault_oidc_binding',
        'Missing browser binding',
      );
      final location = Uri.parse(start.headers.value('location')!);
      final params = location.queryParameters;
      _require(
        location.origin == _issuer && params['code_challenge_method'] == 'S256',
        'Expected issuer and PKCE',
      );
      nonce = params['nonce']!;
      challenge = params['code_challenge']!;
      final before = exchanges;
      if (code == 'access-denied') {
        final errorPath =
            '/auth/oidc/callback?error=access_denied&state=${params['state']}';
        await (await get(
          '/auth/oidc/callback?error=access_denied',
          401,
          cookie: binding,
        )).drain<void>();
        await (await get(errorPath, 401)).drain<void>();
        await (await get(
          errorPath,
          401,
          cookie: Cookie(binding.name, 'wrong'),
        )).drain<void>();
        final denied = await get(errorPath, 303, cookie: binding);
        final deniedLocation = Uri.parse(denied.headers.value('location')!);
        await denied.drain<void>();
        _require(
          deniedLocation.queryParameters['error'] == 'oidc_denied',
          'Expected oidc_denied redirect, got $deniedLocation',
        );
        await (await get(errorPath, 401, cookie: binding)).drain<void>();
        _require(exchanges == before, 'Token endpoint called on OIDC error');
        continue;
      }
      final path = '/auth/oidc/callback?state=${params['state']}&code=$code';
      await (await get(path, 401)).drain<void>();
      await (await get(
        path,
        401,
        cookie: Cookie(binding.name, 'wrong'),
      )).drain<void>();
      _require(exchanges == before, 'Code exchanged without binding');
      final callback = await get(path, 303, cookie: binding);
      final callbackLocation = Uri.parse(callback.headers.value('location')!);
      await callback.drain<void>();
      if (code == 'no-group') {
        _require(
          callbackLocation.queryParameters['error'] == 'oidc_forbidden',
          'Expected oidc_forbidden redirect, got $callbackLocation',
        );
      } else if (code == 'wrong-nonce') {
        _require(
          callbackLocation.queryParameters['error'] == 'oidc_failed',
          'Expected oidc_failed redirect, got $callbackLocation',
        );
      } else {
        _require(
          callbackLocation.path == '/' && callbackLocation.query.isEmpty,
          'Expected root redirect, got $callbackLocation',
        );
      }
      await (await get(path, 401, cookie: binding)).drain<void>();
      _require(exchanges == before + 1, 'State was reused');
      if (code == 'valid') {
        final session = callback.cookies.singleWhere(
          (c) => c.name == 'vnvault',
        );
        final status = await get('/auth/status', 200, cookie: session);
        final json = jsonDecode(
          await status.transform(utf8.decoder).join(),
        ) as Map<String, dynamic>;
        _require(json['admin'] == true, 'Missing OIDC group grant');
        _require(json['providerName'] == 'SSO', 'Missing providerName');
        _require(
          json['allowLocalFallback'] == false,
          'Unexpected allowLocalFallback',
        );
        _require(json['hasLocalAccount'] == false, 'Unexpected hasLocalAccount');
        _require(
          json['displayName'] == 'smoke-oidc-user',
          'Unexpected displayName: ${json['displayName']}',
        );
        Future<Map<String, dynamic>> post(
          String route,
          Map<String, Object?> data,
        ) async {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:8082/auth/$route'),
          );
          request.cookies.add(session);
          request.headers.set('Origin', _origin);
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(data));
          final response = await request.close();
          _require(response.statusCode == 200, 'Failed to call $route');
          return jsonDecode(await response.transform(utf8.decoder).join())
              as Map<String, dynamic>;
        }

        final issued = await post('api-keys', {
          'name': 'policy-test',
          'scopes': ['admin'],
        });
        Future<int> list() async {
          final request = await client.postUrl(
            Uri.parse('http://127.0.0.1:8080/library/list'),
          );
          request.headers.set('X-Api-Key', issued['token'] as String);
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode({'offset': 0}));
          final response = await request.close();
          await response.drain<void>();
          return response.statusCode;
        }

        _require(await list() == 200, 'New key rejected');
        // Model a key persisted by another issuer without modifying the live
        // test server's trust configuration or making a second network call.
        final previous = LibraryAccess.fromEnvironment({
          ...Platform.environment,
          'OIDC_ISSUER': 'https://old.invalid',
        }).policyId;
        await Serverpod.instance.withSession((db) async {
          await db.db.unsafeQuery(
            'UPDATE vv_access SET mode=@policy WHERE id=@id',
            parameters: QueryParameters.named({
              'policy': previous,
              'id': issued['id'],
            }),
          );
        }, enableLogging: false);
        _require(await list() == 401, 'Inactive issuer key retained access');
        await post('api-keys/revoke', {'id': issued['id']});
        final result = await post('logout', {});
        _require(
          (result['redirect'] as String).startsWith('$_issuer/end?'),
          'Missing sign-out endpoint',
        );
      }
    }
    stdout.writeln(
      'OIDC discovery, PKCE, browser binding, signature, nonce, groups, replay, policy rotation and logout passed.',
    );
  } finally {
    client.close(force: true);
    if (running) await Serverpod.instance.shutdown(exitProcess: false);
    await provider?.close(force: true);
    await root.delete(recursive: true);
  }
}
