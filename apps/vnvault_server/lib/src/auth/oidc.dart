part of '../access.dart';

String _url64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String _challenge(String text) => _url64(_digest(text).bytes);

/// Validate claims only after verifying the signature against the issuer's
/// configured keys. Exposed separately for deterministic regression tests.
({String owner, Set<String> groups}) validateClaims(
  Map<String, dynamic> claims, {
  required String issuer,
  required String client,
  required String nonce,
  required String accessToken,
  required int now,
}) {
  final subject = claims['sub'];
  final audience = claims['aud'];
  final audiences = audience is String ? [audience] : audience;
  final exp = claims['exp'], iat = claims['iat'], nbf = claims['nbf'];
  final state = claims['nonce'];
  if (claims['iss'] != issuer ||
      subject is! String ||
      subject.isEmpty ||
      subject.length > 255 ||
      audiences is! List ||
      !audiences.every((e) => e is String) ||
      !audiences.contains(client) ||
      ((audiences.length > 1 || claims.containsKey('azp')) &&
          claims['azp'] != client) ||
      exp is! int ||
      iat is! int ||
      exp <= now ||
      iat > now + 30 ||
      iat < now - 330 ||
      exp <= iat ||
      (nbf != null && (nbf is! int || nbf > now + 30)) ||
      state is! String ||
      !_matches(state, nonce)) {
    throw const FormatException('Invalid identity');
  }
  if (claims.containsKey('at_hash')) {
    final hash = claims['at_hash'];
    if (accessToken.isEmpty ||
        hash is! String ||
        !_matches(hash, _url64(_digest(accessToken).bytes.take(16).toList()))) {
      throw const FormatException('Invalid access token');
    }
  }
  final values = claims['groups'];
  final groups = values is List
      ? values.whereType<String>().toSet()
      : <String>{};
  return (
    owner: 'oidc:${_digest(jsonEncode([issuer, subject]))}',
    groups: groups,
  );
}

class _Oidc {
  _Oidc(Map<String, String> env, this.origin)
    : issuer = env['OIDC_ISSUER'] ?? '',
      client = env['OIDC_CLIENT_ID'] ?? '',
      secret = env['OIDC_CLIENT_SECRET'] ?? '',
      method = env['OIDC_CLIENT_AUTH_METHOD'] ?? 'client_secret_basic',
      autoLogin = env['OIDC_AUTO_LOGIN'] == 'true' {
    if (client.isEmpty ||
        secret.isEmpty ||
        canonicalOrigin(issuer, allowPath: true).scheme != 'https' ||
        !const {'client_secret_basic', 'client_secret_post'}.contains(method)) {
      throw StateError('Invalid OIDC configuration');
    }
  }
  final String issuer, client, secret, method;
  final bool autoLogin;
  final Uri origin;
  final _discoveryAge = Stopwatch();
  final _keysAge = Stopwatch();
  final _attempt = Stopwatch();
  Map<String, dynamic>? _discovery;
  List<Map<String, dynamic>> _keys = [];
  Uri get _callback => origin.resolve('/auth/oidc/callback');

  Uri _endpoint(Object? value) {
    if (value is! String) throw const _Reject(502);
    final uri = canonicalOrigin(value, allowPath: true);
    if (uri.origin != Uri.parse(issuer).origin) throw const _Reject(502);
    return uri;
  }

  Future<Map<String, dynamic>> _json(
    Uri url, {
    Map<String, String>? form,
  }) async {
    final http = io.HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    Future<Map<String, dynamic>> send() async {
      final request = await http.openUrl(form == null ? 'GET' : 'POST', url);
      request.followRedirects = false;
      request.headers.set('accept', 'application/json');
      if (form != null) {
        request.headers.set(
          'content-type',
          'application/x-www-form-urlencoded',
        );
        if (method == 'client_secret_post') {
          form['client_secret'] = secret;
        } else {
          final creds =
              '${Uri.encodeQueryComponent(client)}:${Uri.encodeQueryComponent(secret)}';
          request.headers.set(
            'authorization',
            'Basic ${base64.encode(utf8.encode(creds))}',
          );
        }
        request.write(Uri(queryParameters: form).query);
      }
      final response = await request.close();
      if (response.statusCode != 200) throw const _Reject(502);
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 512 * 1024) throw const _Reject(502);
        bytes.addAll(chunk);
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    }

    try {
      return await send().timeout(const Duration(seconds: 10));
    } on Object {
      throw const _Reject(502);
    } finally {
      http.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _discover() async {
    if (_discovery != null && _discoveryAge.elapsed.inMinutes < 30) {
      return _discovery!;
    }
    final base = issuer.endsWith('/') ? issuer : '$issuer/';
    final discovery = await _json(
      _endpoint('$base.well-known/openid-configuration'),
    );
    if (discovery['issuer'] != issuer) throw const _Reject(502);
    for (final field in [
      'token_endpoint',
      'authorization_endpoint',
      'jwks_uri',
      if (discovery['end_session_endpoint'] != null) 'end_session_endpoint',
    ]) {
      _endpoint(discovery[field]);
    }
    _discovery = discovery;
    _discoveryAge
      ..reset()
      ..start();
    return discovery;
  }

  Future<Uri> start(_Store store, String binding) async {
    final discovery = await _discover();
    final nonce = _random(), state = _random(), verifier = _random();
    await store.saveState(state, binding, verifier, nonce);
    return _endpoint(discovery['authorization_endpoint']).replace(
      queryParameters: {
        'client_id': client,
        'response_type': 'code',
        'scope': 'openid profile groups',
        'redirect_uri': _callback.toString(),
        'nonce': nonce,
        'state': state,
        'code_challenge_method': 'S256',
        'code_challenge': _challenge(verifier),
      },
    );
  }

  Future<Uri?> logout() async {
    final endpoint = _discovery?['end_session_endpoint'];
    if (endpoint == null) return null;
    return _endpoint(endpoint).replace(
      queryParameters: {
        'client_id': client,
        'post_logout_redirect_uri': origin.resolve('/').toString(),
      },
    );
  }

  Future<JsonWebKey> _key(Uri url, String kid) async {
    List<_Row> candidates() => _keys.where((key) {
      final ops = key['key_ops'];
      return key['kid'] == kid &&
          key['kty'] == 'RSA' &&
          key['use'] == 'sig' &&
          (!key.containsKey('alg') || key['alg'] == 'RS256') &&
          (!key.containsKey('key_ops') ||
              (ops is List && ops.contains('verify')));
    }).toList();
    if ((candidates().isEmpty || _keysAge.elapsed.inMinutes >= 30) &&
        (!_attempt.isRunning || _attempt.elapsed.inSeconds >= 30)) {
      _attempt
        ..reset()
        ..start();
      final keys = await _json(url);
      _keys = (keys['keys'] as List<dynamic>).cast<Map<String, dynamic>>();
      _keysAge
        ..reset()
        ..start();
    }
    final found = candidates();
    if (found.length != 1 || _keysAge.elapsed.inMinutes >= 30) {
      throw const _Reject(401);
    }
    return JsonWebKey.fromJson(found.single);
  }

  Future<({String owner, Set<String> groups})> complete(
    _Store store,
    String binding,
    Map<String, List<String>> params,
  ) async {
    final states = params['state'], codes = params['code'];
    if (states == null ||
        states.length != 1 ||
        codes == null ||
        codes.length != 1 ||
        codes.single.isEmpty) {
      throw const _Reject(401);
    }
    final state = await store.takeState(states.single, binding);
    final discovery = await _discover();
    final tokens = await _json(
      _endpoint(discovery['token_endpoint']),
      form: {
        'grant_type': 'authorization_code',
        'client_id': client,
        'code': codes.single,
        'code_verifier': state['verifier'] as String,
        'redirect_uri': _callback.toString(),
      },
    );
    try {
      final parts = (tokens['id_token'] as String).split('.');
      Map<String, dynamic> decode(String s) =>
          jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(s))))
              as Map<String, dynamic>;
      if (parts.length != 3) throw const _Reject(401);
      final header = decode(parts.first);
      final kid = header['kid'];
      if (header['alg'] != 'RS256' ||
          kid is! String ||
          kid.isEmpty ||
          header.containsKey('crit') ||
          header.containsKey('b64')) {
        throw const _Reject(401);
      }
      final key = await _key(_endpoint(discovery['jwks_uri']), kid);
      if (!key.verify(
        ascii.encode(parts.take(2).join('.')),
        base64Url.decode(base64Url.normalize(parts.last)),
        algorithm: 'RS256',
      )) {
        throw const _Reject(401);
      }
      return validateClaims(
        decode(parts[1]),
        issuer: issuer,
        client: client,
        nonce: state['nonce'] as String,
        accessToken: tokens['access_token'] as String,
        now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
    } on Object {
      throw const _Reject(401);
    }
  }
}
