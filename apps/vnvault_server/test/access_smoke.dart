import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Claims the first account in the disposable server check. Never run this
/// against an existing operator database.
Future<void> main() async {
  final random = Random.secure();
  final password = base64Url.encode(
    List.generate(32, (_) => random.nextInt(256)),
  );
  final login = {'username': 'smoke-admin', 'password': password};
  final http = HttpClient()..findProxy = (_) => 'DIRECT';
  var cookie = '';
  final origin = Uri.parse(Platform.environment['PUBLIC_BASE_URL']!).origin;
  final mode = Platform.environment['AUTH_MODE'] ?? 'local';
  Future<Map<String, dynamic>> call(
    String path, {
    Map<String, Object?>? data,
    String? key,
    String? session,
    String? browser,
    String contentType = 'application/json',
    Map<String, String> headers = const {},
    int expected = 200,
    bool allowRevoked = false,
  }) async {
    final port = path.startsWith('/auth/') ? 8082 : 8080;
    final url = Uri.parse('http://127.0.0.1:$port$path');
    final req = await http.openUrl(data == null ? 'GET' : 'POST', url);
    req.followRedirects = false;
    req.persistentConnection = false;
    if (key != null) {
      req.headers.set('X-Api-Key', key);
    } else {
      final value = session ?? cookie;
      if (value.isNotEmpty) req.headers.set('Cookie', value);
      if (data != null && browser != '') {
        req.headers.set('Origin', browser ?? origin);
      }
    }
    headers.forEach(req.headers.set);
    if (data != null) {
      req.headers.set('Content-Type', contentType);
      final bytes = utf8.encode(jsonEncode(data));
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final response = await req.close();
    final text = await response.transform(utf8.decoder).join();
    if (allowRevoked && const {401, 403}.contains(response.statusCode)) {
      return {};
    }
    if (response.statusCode != expected) {
      throw StateError('$path expected $expected, got ${response.statusCode}');
    }
    if (response.headers.value('x-content-type-options') != 'nosniff' ||
        response.headers.value('cache-control') != 'no-store' ||
        response.headers.value('content-security-policy') == null) {
      throw StateError('Missing response protections on $path');
    }
    for (final raw in response.headers['set-cookie'] ?? <String>[]) {
      if (!raw.contains('HttpOnly') ||
          !raw.contains('SameSite=Lax') ||
          (origin.startsWith('https:') && !raw.contains('Secure'))) {
        throw StateError('Missing cookie flags');
      }
      cookie = raw.split(';').first;
    }
    if (path == '/library/profile' && expected == 200) {
      final value = jsonDecode(text);
      if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
        throw StateError('Invalid library profile');
      }
      return {'profile': value};
    }
    if (text.startsWith('{')) return jsonDecode(text) as Map<String, dynamic>;
    return {};
  }

  try {
    await call(
      '/auth/login',
      data: login,
      browser: 'https://example.org',
      expected: 403,
    );
    await call('/auth/logout', data: {}, browser: '', expected: 403);
    await call(
      '/auth/logout',
      data: {},
      contentType: 'text/plain',
      expected: 415,
    );
    if (mode == 'oidc') {
      await call('/auth/oidc/callback?state=x&code=y', expected: 401);
      final binding = origin.startsWith('https:')
          ? '__Host-vnvault_oidc_binding'
          : 'vnvault_oidc_binding';
      await call(
        '/auth/oidc/callback?state=x&code=y',
        session: '$binding=wrong',
        expected: 401,
      );
      stdout.writeln('OIDC browser binding and CSRF checks passed.');
      return;
    }
    if (mode == 'external') {
      const proxy = {'Remote-User': 'test', 'Remote-Groups': 'operators'};
      final result = await call('/auth/status', headers: proxy);
      if (result['admin'] != true ||
          result['user'] != 'external:test' ||
          result['hasLocalAccount'] != false) {
        throw StateError(
          'Expected trusted loopback proxy, operators admin group, and hasLocalAccount=false.',
        );
      }
      await call('/library/list', headers: proxy, data: {'offset': 0});
      await call(
        '/library/list',
        headers: proxy,
        data: {'offset': 0},
        browser: 'https://example.org',
        expected: 403,
      );
      await call('/library/list', data: {'offset': 0}, expected: 401);
      final issued = await call(
        '/auth/api-keys',
        headers: proxy,
        data: {
          'name': 'cross-admin',
          'scopes': ['library.read'],
        },
      );
      final token = issued['token'] as String;
      await call('/library/list', data: {'offset': 0}, key: token);
      await call(
        '/auth/api-keys',
        headers: {'Remote-User': 'regular'},
        expected: 403,
      );
      const other = {'Remote-User': 'operator-2', 'Remote-Groups': 'operators'};
      await call('/library/profile', data: {}, expected: 401);
      final first = await call('/library/profile', data: {}, headers: proxy);
      final named = await call('/library/profile', data: {}, key: token);
      final second = await call('/library/profile', data: {}, headers: other);
      if (first['profile'] != named['profile'] ||
          first['profile'] == second['profile']) {
        throw StateError('Profile does not follow the authenticated owner');
      }
      final keys = await call('/auth/api-keys', headers: other);
      final listed = (keys['keys'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final key = listed.singleWhere((item) => item['id'] == issued['id']);
      if (key['owner'] != 'external:test' || key['active'] != true) {
        throw StateError('Original key owner missing');
      }
      await call(
        '/auth/api-keys/revoke',
        headers: other,
        data: {'id': issued['id']},
      );
      await call('/library/profile', data: {}, key: token, expected: 401);
      await call(
        '/library/list',
        data: {'offset': 0},
        key: token,
        expected: 401,
      );
      stdout.writeln(
        'External group, RPC, operator revocation and CSRF checks passed.',
      );
      return;
    }
    if ((await call('/auth/status'))['setupRequired'] != true) {
      throw StateError('Expected a fresh database');
    }
    await call('/auth/setup', data: login);
    await call('/auth/setup', data: login, expected: 409);
    final status = await call('/auth/status');
    if (status['authenticated'] != true || status['admin'] != true) {
      throw StateError('Admin session missing');
    }
    final first = cookie;
    await call('/auth/login', data: login);
    if (first == cookie) throw StateError('Session was not rotated');
    await call(
      '/library/list',
      data: {'offset': 0},
      session: first,
      expected: 401,
    );
    await call(
      '/library/list',
      data: {'offset': 0},
      browser: 'https://example.org',
      expected: 403,
    );
    await call('/library/list', data: {'offset': 0});
    final issued = await call(
      '/auth/api-keys',
      data: {
        'name': 'probe',
        'scopes': ['library.read'],
      },
    );
    final token = issued['token'] as String;
    await call('/library/list', data: {'offset': 0}, key: token);
    await call('/auth/api-keys', key: token, expected: 403);
    await call(
      '/auth/api-keys',
      data: {
        'name': 'invalid',
        'scopes': ['host.agent', 'admin'],
      },
      expected: 400,
    );
    final keys = await call('/auth/api-keys');
    if ((keys['keys'] as List<dynamic>).length != 1 ||
        jsonEncode(keys).contains(token)) {
      throw StateError('Unsafe token listing');
    }
    await call('/auth/api-keys/revoke', data: {'id': issued['id']});
    await call('/library/list', data: {'offset': 0}, key: token, expected: 401);
    final restricted = await call(
      '/auth/api-keys',
      data: {
        'name': 'agent',
        'scopes': ['host.agent'],
      },
    );
    final agentKey = restricted['token'] as String;
    await call(
      '/library/list',
      data: {'offset': 0},
      key: agentKey,
      expected: 403,
    );
    final previous = cookie;
    final concurrent = await Future.wait([
      call(
        '/auth/password',
        data: {'currentPassword': password, 'password': '${password}v2'},
      ),
      for (var i = 0; i < 3; i++)
        call(
          '/auth/api-keys',
          session: previous,
          data: {
            'name': 'rotation-$i',
            'scopes': ['library.read'],
          },
          allowRevoked: true,
        ),
    ]);
    for (final grant in concurrent.skip(1)) {
      if (grant['token'] case final String stale) {
        await call(
          '/library/list',
          data: {'offset': 0},
          key: stale,
          expected: 401,
        );
      }
    }
    await call(
      '/library/list',
      data: {'offset': 0},
      session: previous,
      expected: 401,
    );
    await call(
      '/library/list',
      data: {'offset': 0},
      key: agentKey,
      expected: 401,
    );
    final last = cookie;
    await call('/auth/logout', data: {});
    await call(
      '/library/list',
      data: {'offset': 0},
      session: last,
      expected: 401,
    );
    await call('/auth/oidc/callback?state=x&code=x', expected: 404);
    stdout.writeln(
      'Setup, CSRF, login rotation, scoped key issue/revoke and logout passed.',
    );
  } finally {
    http.close(force: true);
  }
}
