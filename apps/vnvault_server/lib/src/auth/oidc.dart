import 'dart:convert';
import 'dart:io' as io;

import 'package:crypto/crypto.dart' show sha256, sha384, sha512;
import 'package:jose/jose.dart' show JsonWebKey;

import '../filesystem/random_token.dart';
import 'device_pairing.dart';
import 'http_auth.dart';

typedef OidcJsonFetcher = Future<Map<String, dynamic>> Function(
  Uri url, {
  Map<String, String>? form,
  String? bearer,
});

/// Minimal state-storage contract so [Oidc] carries no Serverpod DB coupling.
abstract interface class OidcStateStore {
  Future<void> saveState(
    String state,
    String browser,
    String verifier,
    String nonce, {
    String? returnQuery,
  });

  Future<Map<String, dynamic>> takeState(String state, String browser);
}

/// Preserves only allow-listed, validated pairing query parameters across an
/// OIDC redirect round-trip. Returns null unless `pair=1` is present once.
String? sanitizePairingReturnQuery(Map<String, List<String>> params) {
  final pairs = params['pair'];
  if (pairs == null || pairs.length != 1 || pairs.single != '1') {
    return null;
  }
  final allowed = <String, String>{'pair': '1'};
  final handoffs = params['handoff'];
  if (handoffs != null && handoffs.length == 1 && handoffs.single == '1') {
    allowed['handoff'] = '1';
  }
  final names = params['deviceName'];
  if (names != null && names.length == 1) {
    try {
      allowed['deviceName'] = validateDeviceName(names.single);
    } on AuthReject {
      // Drop invalid device names instead of breaking sign-in.
    }
  }
  final challenges = params['codeChallenge'];
  if (challenges != null && challenges.length == 1) {
    try {
      allowed['codeChallenge'] = validateCodeChallenge(challenges.single);
    } on AuthReject {
      // Drop invalid PKCE challenges.
    }
  }
  final codes = params['userCode'];
  if (codes != null && codes.length == 1) {
    try {
      allowed['userCode'] = normalizeUserCode(codes.single);
    } on AuthReject {
      // Drop invalid user codes.
    }
  }
  return Uri(queryParameters: allowed).query;
}

const allowedOidcAlgorithms = {
  'RS256',
  'RS384',
  'RS512',
  'PS256',
  'PS384',
  'PS512',
  'ES256',
  'ES384',
  'ES512',
};

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
final _scopeToken = RegExp(r'^[\x21\x23-\x5b\x5d-\x7e]+$');

String _parseProviderName(String? raw) {
  if (raw == null) return 'SSO';
  final cleaned = raw.replaceAll(_controlChars, '').trim();
  if (cleaned.isEmpty) return 'SSO';
  if (cleaned.length > 64) {
    throw StateError('Invalid OIDC_PROVIDER_NAME');
  }
  return cleaned;
}

List<String> _parseScopes(String? raw) {
  if (raw == null) return const ['openid', 'profile', 'groups'];
  final parts = raw
      .trim()
      .split(RegExp(r'\s+'))
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty || parts.any((s) => !_scopeToken.hasMatch(s))) {
    throw StateError('Invalid OIDC_SCOPES');
  }
  final unique = <String>[];
  if (!parts.contains('openid')) unique.add('openid');
  for (final scope in parts) {
    if (!unique.contains(scope)) unique.add(scope);
  }
  return List.unmodifiable(unique);
}

String _expectedAtHash(String accessToken, String algorithm) {
  final bytes = utf8.encode(accessToken);
  final (digest, width) = switch (algorithm) {
    'RS256' || 'PS256' || 'ES256' => (sha256.convert(bytes).bytes, 16),
    'RS384' || 'PS384' || 'ES384' => (sha384.convert(bytes).bytes, 24),
    'RS512' || 'PS512' || 'ES512' => (sha512.convert(bytes).bytes, 32),
    _ => throw const FormatException('Unsupported algorithm'),
  };
  return _url64(digest.take(width).toList());
}

bool _keyMatchesAlgorithm(Map<String, dynamic> key, String alg) {
  final ops = key['key_ops'];
  if (key.containsKey('use') && key['use'] != 'sig') return false;
  if (key.containsKey('alg') && key['alg'] != alg) return false;
  if (key.containsKey('key_ops') && (ops is! List || !ops.contains('verify'))) {
    return false;
  }
  return switch (alg) {
    'RS256' || 'RS384' || 'RS512' || 'PS256' || 'PS384' || 'PS512' =>
      key['kty'] == 'RSA',
    'ES256' => key['kty'] == 'EC' && key['crv'] == 'P-256',
    'ES384' => key['kty'] == 'EC' && key['crv'] == 'P-384',
    'ES512' => key['kty'] == 'EC' && key['crv'] == 'P-521',
    _ => false,
  };
}

String _url64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String _challenge(String text) => _url64(authDigest(text).bytes);

String? _parseDisplayName(Map<String, dynamic> claims) {
  for (final key in const ['preferred_username', 'name', 'email']) {
    final value = claims[key];
    if (value is! String) continue;
    final cleaned = value.replaceAll(_controlChars, '').trim();
    if (cleaned.isNotEmpty) {
      return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
    }
  }
  return null;
}

/// Validate claims only after verifying the signature against the issuer's
/// configured keys. Exposed separately for deterministic regression tests.
({String owner, Set<String> groups, String? displayName}) validateClaims(
  Map<String, dynamic> claims, {
  required String issuer,
  required String client,
  required String nonce,
  required String? accessToken,
  required int now,
  String algorithm = 'RS256',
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
      !authMatches(state, nonce)) {
    throw const FormatException('Invalid identity');
  }
  if (claims.containsKey('at_hash')) {
    final hash = claims['at_hash'];
    if (accessToken == null ||
        accessToken.isEmpty ||
        hash is! String ||
        !authMatches(hash, _expectedAtHash(accessToken, algorithm))) {
      throw const FormatException('Invalid access token');
    }
  }
  final values = claims['groups'];
  final groups = values is List
      ? values.whereType<String>().toSet()
      : <String>{};
  return (
    owner: 'oidc:${authDigest(jsonEncode([issuer, subject]))}',
    groups: groups,
    displayName: _parseDisplayName(claims),
  );
}

class Oidc {
  Oidc(Map<String, String> env, this.origin, {this._fetchJson})
    : issuer = env['OIDC_ISSUER'] ?? '',
      client = env['OIDC_CLIENT_ID'] ?? '',
      secret = env['OIDC_CLIENT_SECRET'] ?? '',
      method = env['OIDC_CLIENT_AUTH_METHOD'] ?? 'client_secret_basic',
      autoLogin = env['OIDC_AUTO_LOGIN'] == 'true',
      providerName = _parseProviderName(env['OIDC_PROVIDER_NAME']),
      scopes = _parseScopes(env['OIDC_SCOPES']),
      allowLocalFallback = env['OIDC_ALLOW_LOCAL_FALLBACK'] == 'true' {
    if (client.isEmpty ||
        secret.isEmpty ||
        canonicalOrigin(issuer, allowPath: true).scheme != 'https' ||
        !const {'client_secret_basic', 'client_secret_post'}.contains(method)) {
      throw StateError('Invalid OIDC configuration');
    }
  }

  final String issuer, client, secret, method, providerName;
  final List<String> scopes;
  final bool autoLogin, allowLocalFallback;
  final Uri origin;
  final OidcJsonFetcher? _fetchJson;
  final _discoveryAge = Stopwatch();
  final _keysAge = Stopwatch();
  final _attempt = Stopwatch();
  Map<String, dynamic>? _discovery;
  List<Map<String, dynamic>> _keys = [];
  Future<Map<String, dynamic>>? _discoveryInFlight;
  Future<void>? _keysInFlight;
  Uri get _callback => origin.resolve('/auth/oidc/callback');

  Uri _endpoint(Object? value) {
    if (value is! String) throw const AuthReject(502);
    final uri = canonicalOrigin(value, allowPath: true);
    if (uri.origin != Uri.parse(issuer).origin) throw const AuthReject(502);
    return uri;
  }

  Future<Map<String, dynamic>> _json(
    Uri url, {
    Map<String, String>? form,
    String? bearer,
  }) async {
    if (_fetchJson != null) {
      return _fetchJson(url, form: form, bearer: bearer);
    }
    final http = io.HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    Future<Map<String, dynamic>> send() async {
      final request = await http.openUrl(form == null ? 'GET' : 'POST', url);
      request.followRedirects = false;
      request.headers.set('accept', 'application/json');
      if (bearer != null) {
        request.headers.set('authorization', 'Bearer $bearer');
      }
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
      if (response.statusCode != 200) throw const AuthReject(502);
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 512 * 1024) {
          throw const AuthReject(502);
        }
        bytes.addAll(chunk);
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    }

    try {
      return await send().timeout(const Duration(seconds: 10));
    } on Object {
      throw const AuthReject(502);
    } finally {
      http.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _discover() {
    if (_discovery != null && _discoveryAge.elapsed.inMinutes < 30) {
      return Future.value(_discovery!);
    }
    return _discoveryInFlight ??= () async {
      try {
        final base = issuer.endsWith('/') ? issuer : '$issuer/';
        final discovery = await _json(
          _endpoint('$base.well-known/openid-configuration'),
        );
        if (discovery['issuer'] != issuer) throw const AuthReject(502);
        for (final field in [
          'token_endpoint',
          'authorization_endpoint',
          'jwks_uri',
          if (discovery['userinfo_endpoint'] != null) 'userinfo_endpoint',
          if (discovery['end_session_endpoint'] != null) 'end_session_endpoint',
        ]) {
          _endpoint(discovery[field]);
        }
        _discovery = discovery;
        _discoveryAge
          ..reset()
          ..start();
        return discovery;
      } finally {
        _discoveryInFlight = null;
      }
    }();
  }

  Future<Uri> start(
    OidcStateStore store,
    String binding, {
    String? returnQuery,
  }) async {
    final discovery = await _discover();
    final nonce = randomBase64UrlToken();
    final state = randomBase64UrlToken();
    final verifier = randomBase64UrlToken();
    await store.saveState(
      state,
      binding,
      verifier,
      nonce,
      returnQuery: returnQuery,
    );
    return _endpoint(discovery['authorization_endpoint']).replace(
      queryParameters: {
        'client_id': client,
        'response_type': 'code',
        'scope': scopes.join(' '),
        'redirect_uri': _callback.toString(),
        'nonce': nonce,
        'state': state,
        'code_challenge_method': 'S256',
        'code_challenge': _challenge(verifier),
      },
    );
  }

  Future<Uri?> logout({
    Duration discoveryTimeout = const Duration(seconds: 5),
  }) async {
    Map<String, dynamic>? discovery = _discovery;
    if (discovery == null) {
      try {
        discovery = await _discover().timeout(discoveryTimeout);
      } on Object {
        // Still allow callers to clear the local session cookie when IdP
        // discovery is unreachable or slow after a restart.
        return null;
      }
    }
    final endpoint = discovery['end_session_endpoint'];
    if (endpoint == null) return null;
    try {
      return _endpoint(endpoint).replace(
        queryParameters: {
          'client_id': client,
          'post_logout_redirect_uri': origin.resolve('/').toString(),
        },
      );
    } on Object {
      return null;
    }
  }

  Future<void> _refreshKeys(Uri url) => _keysInFlight ??= () async {
    try {
      _attempt
        ..reset()
        ..start();
      final keys = await _json(url);
      _keys = (keys['keys'] as List<dynamic>).cast<Map<String, dynamic>>();
      _keysAge
        ..reset()
        ..start();
    } finally {
      _keysInFlight = null;
    }
  }();

  Future<JsonWebKey> _key(Uri url, String kid, String alg) async {
    List<Map<String, dynamic>> candidates() => _keys
        .where((key) => key['kid'] == kid && _keyMatchesAlgorithm(key, alg))
        .toList();
    if (_keysInFlight != null) {
      await _keysInFlight;
    }
    if ((candidates().isEmpty || _keysAge.elapsed.inMinutes >= 30) &&
        (!_attempt.isRunning || _attempt.elapsed.inSeconds >= 30)) {
      await _refreshKeys(url);
    }
    final found = candidates();
    if (found.length != 1 || _keysAge.elapsed.inMinutes >= 30) {
      throw const AuthReject(401);
    }
    // jose 0.3.5+2 omits PS* from JsonWebAlgorithm.allAlgorithms even though
    // crypto_keys supports them. Algorithm matching is already enforced above.
    final normalized = Map<String, dynamic>.from(found.single)..remove('alg');
    return JsonWebKey.fromJson(normalized);
  }

  Future<
    ({String owner, Set<String> groups, String? displayName, String? returnQuery})
  >
  complete(
    OidcStateStore store,
    String binding,
    Map<String, List<String>> params,
  ) async {
    final states = params['state'], codes = params['code'];
    if (states == null ||
        states.length != 1 ||
        codes == null ||
        codes.length != 1 ||
        codes.single.isEmpty) {
      throw const AuthReject(401);
    }
    final state = await store.takeState(states.single, binding);
    final rawReturnQuery = state['return_query'];
    final returnQuery = rawReturnQuery is String && rawReturnQuery.isNotEmpty
        ? rawReturnQuery
        : null;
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
      if (parts.length != 3) throw const AuthReject(401);
      final header = decode(parts.first);
      final alg = header['alg'];
      final kid = header['kid'];
      if (alg is! String ||
          !allowedOidcAlgorithms.contains(alg) ||
          kid is! String ||
          kid.isEmpty ||
          header.containsKey('crit') ||
          header.containsKey('b64')) {
        throw const AuthReject(401);
      }
      final key = await _key(_endpoint(discovery['jwks_uri']), kid, alg);
      if (!key.verify(
        ascii.encode(parts.take(2).join('.')),
        base64Url.decode(base64Url.normalize(parts.last)),
        algorithm: alg,
      )) {
        throw const AuthReject(401);
      }
      final rawAccessToken = tokens['access_token'];
      if (rawAccessToken != null && rawAccessToken is! String) {
        throw const AuthReject(401);
      }
      final claimed = decode(parts[1]);
      var identity = validateClaims(
        claimed,
        issuer: issuer,
        client: client,
        nonce: state['nonce'] as String,
        accessToken: rawAccessToken as String?,
        algorithm: alg,
        now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      if ((identity.groups.isEmpty || identity.displayName == null) &&
          rawAccessToken != null &&
          rawAccessToken.isNotEmpty &&
          discovery['userinfo_endpoint'] != null) {
        final userInfo = await _json(
          _endpoint(discovery['userinfo_endpoint']),
          bearer: rawAccessToken,
        );
        final userSub = userInfo['sub'];
        if (userSub is! String ||
            !authMatches(userSub, claimed['sub'] as String)) {
          throw const AuthReject(401);
        }
        final rawGroups = userInfo['groups'];
        final groups = identity.groups.isNotEmpty
            ? identity.groups
            : rawGroups is List
            ? rawGroups.whereType<String>().toSet()
            : <String>{};
        identity = (
          owner: identity.owner,
          groups: groups,
          displayName: identity.displayName ?? _parseDisplayName(userInfo),
        );
      }
      return (
        owner: identity.owner,
        groups: identity.groups,
        displayName: identity.displayName,
        returnQuery: returnQuery,
      );
    } on AuthReject {
      rethrow;
    } on Object {
      throw const AuthReject(401);
    }
  }
}
