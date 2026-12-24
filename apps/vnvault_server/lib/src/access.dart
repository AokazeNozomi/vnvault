import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:jose/jose.dart' show JsonWebKey;
import 'package:serverpod/serverpod.dart';

import 'auth/policy.dart';

part 'auth/oidc.dart';
part 'auth/routes.dart';
part 'auth/store.dart';

const _readerScopes = {
  'library.read',
  'library.download',
  'sessions.control',
  'saves.write',
};
const _adminScopes = {..._readerScopes, 'admin'};
Set<String> _csv(String? value) =>
    value?.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet() ??
    {};

final class _Reject implements Exception {
  const _Reject(this.status);
  final int status;
}

String? _one(Request request, String name) {
  final values = request.headers[name];
  if (values == null) return null;
  if (values.length != 1) throw const _Reject(400);
  return values.single;
}

String? _cookie(Request request, String name) {
  String? result;
  for (final line in request.headers['cookie'] ?? const <String>[]) {
    for (final pair in line.split(';')) {
      final field = pair.trim();
      if (field.startsWith('$name=')) {
        if (result != null) throw const _Reject(400);
        result = field.substring(name.length + 1);
      }
    }
  }
  return result;
}

Set<String> _identityScopes(
  Set<String> groups,
  Set<String> allowed,
  Set<String> admins,
) {
  if (allowed.isNotEmpty && allowed.intersection(groups).isEmpty) {
    throw const _Reject(403);
  }
  return admins.intersection(groups).isEmpty ? _readerScopes : _adminScopes;
}

final class LibraryAccess {
  LibraryAccess._(
    this.origin,
    this.mode,
    this.policyId,
    this.browserEnabled,
    this._trust,
    this._key,
    this._agent,
    this._keyScopes,
    this._allowed,
    this._admins,
    this._oidc,
  );
  final Uri origin;
  final String mode;

  /// Namespaces credentials and pending OIDC logins. A changed trust policy
  /// must not inherit grants from the previous identity provider.
  final String policyId;
  final bool browserEnabled;
  final ProxyTrust _trust;
  final Digest? _key, _agent;
  final Set<String> _keyScopes, _allowed, _admins;
  final _Oidc? _oidc;
  final _limits = RequestLimits();
  // Rate classification only. Every call still authenticates against the
  // current policy and verifies the individual host secret in the broker.
  final _agentTraffic = <Digest>{};
  final _original = ContextProperty<Request>();
  final _rpcPaths = <String>{};

  /// Serverpod handles OPTIONS and dispatch failures outside app middleware.
  /// Configure these defaults on the server itself, replacing wildcard CORS.
  final rpcHeaders = Headers.fromMap({
    'x-content-type-options': ['nosniff'],
    'referrer-policy': ['no-referrer'],
    'cache-control': ['no-store'],
    'x-frame-options': ['DENY'],
    'content-security-policy': ["default-src 'none'; frame-ancestors 'none'"],
  });
  bool _ready = false;
  bool get _secure => origin.scheme == 'https';
  String get _sessionName => _secure ? '__Host-vnvault' : 'vnvault';
  String get _bindingName =>
      _secure ? '__Host-vnvault_oidc_binding' : 'vnvault_oidc_binding';

  factory LibraryAccess.fromEnvironment(Map<String, String> env) {
    final mode = env['AUTH_MODE'] ?? 'local';
    final trust = ProxyTrust(env['TRUSTED_PROXIES']);
    if (!const {'local', 'external', 'oidc'}.contains(mode)) {
      throw StateError('Invalid AUTH_MODE');
    }
    if (mode == 'external' && !trust.configured) {
      throw StateError('External login requires TRUSTED_PROXIES');
    }
    final public = env['PUBLIC_BASE_URL'];
    final origin = canonicalOrigin(public ?? 'http://localhost:8082');
    Digest? readKey(String name) {
      final value = env[name];
      if (value == null) return null;
      if (!RegExp(r'^[a-zA-Z0-9_-]{32,128}$').hasMatch(value)) {
        throw StateError('Invalid $name');
      }
      return _digest(value);
    }

    final key = readKey('API_KEY');
    final agent = readKey('HOST_AGENT_KEY');
    if (agent != null && agent == key) {
      throw StateError('Use separate host credentials');
    }
    if (public == null && (mode != 'local' || key == null)) {
      throw StateError('Set PUBLIC_BASE_URL or a local API_KEY');
    }
    final scopes = _csv(env['API_KEY_SCOPES'] ?? 'library.read');
    if (scopes.isEmpty || !_adminScopes.containsAll(scopes)) {
      throw StateError('Invalid API_KEY_SCOPES');
    }
    final name = mode.toUpperCase();
    final allowed = _csv(env['${name}_ALLOWED_GROUPS']);
    final admins = _csv(env['${name}_ADMIN_GROUPS']);
    final oidc = mode == 'oidc' ? _Oidc(env, origin) : null;
    final policy = _digest(
      jsonEncode([
        'vnvault-access-v1',
        origin.origin,
        mode,
        _csv(env['TRUSTED_PROXIES']).toList()..sort(),
        allowed.toList()..sort(),
        admins.toList()..sort(),
        if (oidc != null) [oidc.issuer, oidc.client, oidc.method],
      ]),
    );
    return LibraryAccess._(
      origin,
      mode,
      '$mode:$policy',
      public != null,
      trust,
      key,
      agent,
      scopes.contains('admin') ? _adminScopes : scopes,
      allowed,
      admins,
      oidc,
    );
  }

  AuthenticationInfo? check(String token) {
    if (token.length > 128 || token.isEmpty) return null;
    final hash = _digest(token);
    if (_agent == hash) {
      return AuthenticationInfo('host-agent', {
        const Scope('host.agent'),
      }, authId: 'host');
    }
    if (_key != hash) return null;
    return AuthenticationInfo(
      'local-reader',
      _keyScopes.map(Scope.new).toSet(),
      authId: 'environment',
    );
  }

  Future<void> initialize(Serverpod pod) async {
    for (final entry in pod.endpoints.connectors.entries) {
      final endpoint = entry.value.endpoint;
      // The framework also registers public helpers such as cloud storage.
      // Only explicitly scoped, authenticated methods enter the allowlist.
      if (!endpoint.requireLogin || endpoint.requiredScopes.isEmpty) continue;
      for (final method in entry.value.methodConnectors.keys) {
        _rpcPaths.add('/${entry.key}/$method');
      }
    }
    if (browserEnabled) {
      await pod.withSession(
        (session) => _Store(session, policyId).initialize(),
        enableLogging: false,
      );
    }
    _ready = true;
  }

  void mount(Serverpod pod) {
    pod.server.addMiddleware((next) => _protect(next, rpc: true));
    pod.webServer.addMiddleware((next) => _protect(next, rpc: false), '/');
    pod.webServer.addRoute(_AuthRoutes(this), '/auth/**');
  }

  /// Relic stores the original request on the request itself. The internal
  /// marker only activates Serverpod's auth hook and never grants access.
  Future<AuthenticationInfo?> authenticate(Session session, String key) async {
    final request = session.request;
    final original = request == null ? null : _original[request];
    if (original == null) return null;
    final caller = await authorize(session, original);
    final token = _machineToken(original);
    if (token != null && token.length == 43) {
      final digest = _digest(token);
      _agentTraffic.remove(digest);
      if (caller?.scopes.contains(const Scope('host.agent')) == true) {
        if (_agentTraffic.length >= 256) {
          _agentTraffic.remove(_agentTraffic.first);
        }
        _agentTraffic.add(digest);
      }
    }
    return caller;
  }

  String? _machineToken(Request request) {
    final header = _one(request, 'authorization');
    final key = _one(request, 'x-api-key');
    if (header != null && (key != null || !header.startsWith('Bearer '))) {
      throw const _Reject(401);
    }
    return key ?? header?.substring(7);
  }

  Future<AuthenticationInfo?> authorize(
    Session session,
    Request request,
  ) async {
    if (!_ready) return null;
    final token = _machineToken(request);
    if (token != null) {
      final machine = check(token);
      if (machine != null || !browserEnabled) return machine;
      return _Store(session, policyId).lookup(token, browser: false);
    }
    if (!browserEnabled) return null;
    if (mode == 'external') {
      if (!_trust.trusts(request.connectionInfo.remote.address.toString())) {
        return null;
      }
      final name = _one(request, 'remote-user');
      if (name == null ||
          name.trim().isEmpty ||
          name.length > 256 ||
          name.contains(',')) {
        return null;
      }
      final groups = _csv(_one(request, 'remote-groups'));
      return AuthenticationInfo(
        'external:$name',
        _identityScopes(groups, _allowed, _admins).map(Scope.new).toSet(),
        authId: 'proxy',
      );
    }
    final cookie = _cookie(request, _sessionName);
    if (cookie == null) return null;
    return _Store(session, policyId).lookup(cookie, browser: true);
  }

  Handler _protect(Handler next, {required bool rpc}) => (request) async {
    final response = await _dispatch(next, request, rpc);
    if (response is! Response) return response;
    final files = !rpc && request.url.path.startsWith('/api/v1/files');
    final headers = response.headers.toMap()
      ..addAll(rpcHeaders.toMap())
      ..['content-security-policy'] = [
        if (files)
          "sandbox; default-src 'none'; frame-ancestors 'none'"
        else if (rpc || request.url.path.startsWith('/auth/'))
          "default-src 'none'; frame-ancestors 'none'"
        else
          "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; "
              "style-src 'self' 'unsafe-inline'; worker-src 'self' blob:; "
              "img-src 'self' data: blob:; object-src 'none'; "
              "base-uri 'self'; form-action 'self'; frame-ancestors 'none'",
      ];
    return response.copyWith(headers: Headers.fromMap(headers));
  };

  Future<Result> _dispatch(Handler next, Request request, bool rpc) async {
    try {
      final path = request.url.path;
      final auth = !rpc && path.startsWith('/auth/');
      final files =
          !rpc &&
          (path == '/api/v1/files' || path.startsWith('/api/v1/files/'));
      if (!rpc && !auth && !files) return await next(request);
      if (!_ready) return Response(503);
      if (auth && !browserEnabled) return Response(404);
      final peer = request.connectionInfo.remote.address.toString();
      if (mode == 'external' && !_trust.trusts(peer)) return Response(401);
      final address = _trust.client(
        peer,
        request.headers['x-forwarded-for'] ?? const [],
      );
      final machine = _machineToken(request);
      final agentPath =
          rpc && (path == '/hostAgent/poll' || path == '/hostAgent/sync');
      final digest = agentPath && machine != null && machine.length <= 128
          ? _digest(machine)
          : null;
      final reserved =
          digest != null &&
          (digest == _agent || _agentTraffic.contains(digest));
      if (!reserved &&
          !_limits.take(
            address,
            files: files,
            saves: rpc && path == '/save/sync',
            login:
                auth &&
                const {
                  '/auth/login',
                  '/auth/password',
                  '/auth/setup',
                  '/auth/oidc/login',
                }.contains(path),
          )) {
        final wait = 60 - DateTime.now().second;
        return Response(
          429,
          headers: Headers.fromMap({
            'retry-after': ['$wait'],
          }),
        );
      }
      final source = _one(request, 'origin');
      final referer = _one(request, 'referer');
      final writes =
          request.method != Method.get && request.method != Method.head;
      final hasCookies = request.headers['cookie'] != null;
      if (machine != null && (hasCookies || source != null)) {
        return Response(403);
      }
      if (source != null && source != origin.origin) return Response(403);
      if (writes &&
          machine == null &&
          (auth || hasCookies || mode == 'external')) {
        final from = referer == null ? null : Uri.tryParse(referer);
        if (source == null &&
            (from == null ||
                !from.hasAuthority ||
                !const {'http', 'https'}.contains(from.scheme) ||
                from.origin != origin.origin)) {
          return Response(403);
        }
      }
      if (rpc && (request.method != Method.post || !_rpcPaths.contains(path))) {
        return Response(404);
      }
      if ((rpc || auth) &&
          writes &&
          _one(
                request,
                'content-type',
              )?.split(';').first.trim().toLowerCase() !=
              'application/json') {
        return Response(415);
      }
      if (rpc) {
        if (machine == null &&
            mode != 'external' &&
            _cookie(request, _sessionName) == null) {
          return Response(401);
        }
        _original[request] = request;
        final headers = request.headers.toMap()
          ..remove('cookie')
          ..remove('x-api-key')
          ..['authorization'] = ['Bearer vnvault-request'];
        request = request.copyWith(headers: Headers.fromMap(headers));
      }
      return await next(request);
    } on _Reject catch (e) {
      return Response(e.status);
    } on FormatException {
      return Response(400);
    }
  }
}
