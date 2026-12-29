import 'dart:convert';

import 'package:serverpod/serverpod.dart';

import '../filesystem/random_token.dart';
import 'access.dart';
import 'device_pairing.dart';
import 'http_auth.dart';
import 'oidc.dart';
import 'store.dart';

class _TrackingStateStore implements OidcStateStore {
  _TrackingStateStore(this._delegate);
  final OidcStateStore _delegate;
  bool stateConsumed = false;

  @override
  Future<void> saveState(
    String state,
    String browser,
    String verifier,
    String nonce, {
    String? returnQuery,
  }) => _delegate.saveState(
    state,
    browser,
    verifier,
    nonce,
    returnQuery: returnQuery,
  );

  @override
  Future<Map<String, dynamic>> takeState(String state, String browser) async {
    final result = await _delegate.takeState(state, browser);
    stateConsumed = true;
    return result;
  }
}

class AuthRoutes extends Route {
  AuthRoutes(this.access) : super(methods: const {Method.get, Method.post});
  final LibraryAccess access;

  String cookie(String name, String value, {int seconds = 43200}) =>
      '$name=$value; Path=/; Max-Age=$seconds; HttpOnly; SameSite=Lax'
      '${access.isSecure ? '; Secure' : ''}';

  Response _json(
    Map<String, Object?> value, {
    List<String> cookies = const [],
    int status = 200,
  }) => Response(
    status,
    headers: Headers.fromMap({
      'content-type': ['application/json; charset=utf-8'],
      if (cookies.isNotEmpty) 'set-cookie': cookies,
    }),
    body: Body.fromString(jsonEncode(value), mimeType: MimeType.json),
  );

  Response _redirect(Uri uri, List<String> cookies) => Response(
    303,
    headers: Headers.fromMap({
      'location': [uri.toString()],
      'set-cookie': cookies,
    }),
  );

  @override
  Future<Response> handleCall(Session session, Request request) async {
    try {
      if (!access.browserEnabled || !access.isReady) return Response(404);
      final path = request.url.path;
      final store = AuthStore(session, access.policyId);
      final machine = access.machineToken(request);
      if (machine != null) {
        final valid = await access.authorize(session, request);
        if (valid == null) return Response(401);
        if (request.method != Method.post || path != '/auth/device/logout') {
          return Response(403);
        }
        final authId = valid.authId;
        if (const {'environment', 'host', 'proxy'}.contains(authId)) {
          return Response(403);
        }
        await store.revokeSelf(authId, access.policyId);
        return _json({'ok': true});
      }
      final old = authCookie(request, access.sessionCookieName);
      final oidc = access.oidc;
      if (request.method == Method.get && oidc != null) {
        if (path == '/auth/oidc/login') {
          final binding = randomBase64UrlToken();
          final returnQuery = sanitizePairingReturnQuery(
            request.url.queryParametersAll,
          );
          final url = await oidc.start(
            store,
            binding,
            returnQuery: returnQuery,
          );
          return _redirect(url, [
            cookie(access.bindingCookieName, binding, seconds: 300),
          ]);
        }
        if (path == '/auth/oidc/callback') {
          final binding = authCookie(request, access.bindingCookieName);
          if (binding == null) return Response(401);
          final params = request.url.queryParametersAll;
          final clearBinding = cookie(
            access.bindingCookieName,
            '',
            seconds: 0,
          );
          if (params['error'] != null && params['error']!.isNotEmpty) {
            final states = params['state'];
            if (states == null || states.length != 1 || states.single.isEmpty) {
              throw const AuthReject(401);
            }
            await store.takeState(states.single, binding);
            return _redirect(
              access.origin.resolve('/?error=oidc_denied'),
              [clearBinding],
            );
          }
          final trackedStore = _TrackingStateStore(store);
          final ({
            String owner,
            Set<String> groups,
            String? displayName,
            String? returnQuery,
          })
          identity;
          final Set<String> granted;
          try {
            identity = await oidc.complete(trackedStore, binding, params);
            granted = identityScopes(
              identity.groups,
              access.allowedGroups,
              access.adminGroups,
            );
          } on AuthReject catch (e) {
            if (!trackedStore.stateConsumed) rethrow;
            if (e.status == 403) {
              return _redirect(
                access.origin.resolve('/?error=oidc_forbidden'),
                [clearBinding],
              );
            }
            if (e.status == 401 || e.status == 502) {
              return _redirect(
                access.origin.resolve('/?error=oidc_failed'),
                [clearBinding],
              );
            }
            rethrow;
          }
          await store.logout(old);
          final credential = await store.issue(
            identity.owner,
            access.mode,
            granted,
            displayName: identity.displayName,
          );
          final returnQuery = identity.returnQuery;
          return _redirect(
            access.origin.resolve(
              returnQuery == null || returnQuery.isEmpty
                  ? '/'
                  : '/?$returnQuery',
            ),
            [
              cookie(access.sessionCookieName, credential.token),
              clearBinding,
            ],
          );
        }
      }

      final identity = await access.authorize(session, request);
      final admin = identity?.scopes.contains(const Scope('admin')) ?? false;
      if (request.method == Method.get) {
        if (path == '/auth/status') {
          final hasLocalAccount =
              access.allowLocalFallback && await store.admin() != null;
          final displayName = identity == null
              ? null
              : await store.displayNameFor(identity);
          return _json({
            'mode': access.mode,
            'providerName': access.providerName,
            'allowLocalFallback': access.allowLocalFallback,
            'hasLocalAccount': hasLocalAccount,
            'setupRequired': access.mode == 'local' && !hasLocalAccount,
            'authenticated': identity != null,
            'admin': admin,
            'user': identity?.userIdentifier,
            'displayName': displayName,
            'scopes':
                identity?.scopes.map((s) => s.name).toList() ?? <String>[],
            'autoLogin': oidc?.autoLogin ?? false,
          });
        }
        if (path == '/auth/api-keys') {
          if (identity == null || !admin) {
            return Response(identity == null ? 401 : 403);
          }
          return _json({'keys': await store.keys()});
        }
        return Response(404);
      }
      final data = jsonDecode(await request.readAsString(maxLength: 8192));
      if (data is! Map<String, dynamic>) return Response(400);
      String field(String key) {
        final value = data[key];
        if (value is! String || value.isEmpty) throw const AuthReject(400);
        return value;
      }

      final pairing = DevicePairingService(store);
      if (path == '/auth/device/start') {
        final result = await pairing.start(
          deviceName: field('deviceName'),
          codeChallenge: field('codeChallenge'),
          origin: access.origin,
        );
        return _json(result);
      }
      if (path == '/auth/device/poll') {
        final rawDeviceCode = data['deviceCode'];
        final rawPairingCode = data['pairingCode'];
        if ((rawDeviceCode != null && rawDeviceCode is! String) ||
            (rawPairingCode != null && rawPairingCode is! String)) {
          return Response(400);
        }
        final result = await pairing.poll(
          deviceCode: rawDeviceCode as String?,
          pairingCode: rawPairingCode as String?,
          codeVerifier: field('codeVerifier'),
          currentMode: access.mode,
          allowLocalFallback: access.allowLocalFallback,
        );
        final status = switch (result['status']) {
          'pending' => 202,
          'denied' => 403,
          _ => 200,
        };
        return _json(result, status: status);
      }
      if (path == '/auth/device/login') {
        if (!access.allowLocalFallback) return Response(403);
        final name = field('username');
        final password = field('password');
        final deviceName = validateDeviceName(field('deviceName'));
        final hash = await store.login(name, password);
        final owner = 'local:$name';
        final issued = await store.issue(
          owner,
          access.mode,
          adminScopes,
          name: deviceName,
          verifiedHash: hash,
          skipParentSession: true,
        );
        return _json({
          'token': issued.token,
          'id': issued.id,
          'user': owner,
          'displayName': name,
          'admin': true,
          'scopes': adminScopes.toList(),
        });
      }
      if (path == '/auth/device/authorize') {
        if (identity == null) return Response(401);
        final displayName = await store.displayNameFor(identity);
        final scopes = identity.scopes
            .map((s) => s.name)
            .whereType<String>()
            .toSet();
        final handoff = data['handoff'];
        if (handoff == true) {
          final result = await pairing.createHandoff(
            deviceName: field('deviceName'),
            codeChallenge: field('codeChallenge'),
            owner: identity.userIdentifier,
            displayName: displayName,
            scopes: scopes,
            mode: access.mode,
            sessionId: identity.authId,
          );
          return _json(result);
        }
        if (handoff != null && handoff is! bool) return Response(400);
        final approve = data['approve'];
        if (approve is! bool) return Response(400);
        final result = await pairing.authorize(
          userCode: field('userCode'),
          approve: approve,
          owner: identity.userIdentifier,
          displayName: displayName,
          scopes: scopes,
          mode: access.mode,
          sessionId: identity.authId,
        );
        return _json(result);
      }
      if (path == '/auth/logout') {
        await store.logout(old);
        final redirect = await oidc?.logout();
        return _json(
          {'ok': true, if (redirect != null) 'redirect': redirect.toString()},
          cookies: [cookie(access.sessionCookieName, '', seconds: 0)],
        );
      }
      if (path == '/auth/setup' && access.mode == 'local') {
        final name = field('username');
        final hash = await store.setup(name, field('password'));
        final owner = 'local:$name';
        await store.logout(old);
        final issued = await store.issue(
          owner,
          access.mode,
          adminScopes,
          verifiedHash: hash,
        );
        return _json(
          {'ok': true},
          cookies: [cookie(access.sessionCookieName, issued.token)],
        );
      }
      if (path == '/auth/login' && access.allowLocalFallback) {
        final name = field('username');
        final hash = await store.login(name, field('password'));
        final owner = 'local:$name';
        await store.logout(old);
        final issued = await store.issue(
          owner,
          access.mode,
          adminScopes,
          verifiedHash: hash,
        );
        return _json(
          {'ok': true},
          cookies: [cookie(access.sessionCookieName, issued.token)],
        );
      }
      if (path == '/auth/password' && access.allowLocalFallback) {
        if (identity == null || !admin) {
          return Response(identity == null ? 401 : 403);
        }
        final password = field('password');
        final owner = identity.userIdentifier;
        if (owner.startsWith('local:')) {
          final hash = await store.changePassword(
            owner,
            field('currentPassword'),
            password,
          );
          await store.logout(old);
          final issued = await store.issue(
            owner,
            access.mode,
            adminScopes,
            verifiedHash: hash,
          );
          return _json(
            {'ok': true},
            cookies: [cookie(access.sessionCookieName, issued.token)],
          );
        }
        if (owner.startsWith('oidc:')) {
          await store.setLocalPassword(field('username'), password);
          return _json({'ok': true});
        }
        return Response(403);
      }
      if (identity == null || !admin) {
        return Response(identity == null ? 401 : 403);
      }
      if (path == '/auth/api-keys') {
        final label = field('name').trim();
        final requested = data['scopes'];
        if (label.isEmpty ||
            label.length > 80 ||
            requested is! List ||
            requested.isEmpty ||
            requested.any(
              (s) =>
                  s is! String ||
                  !(s == 'host.agent' || adminScopes.contains(s)),
            )) {
          return Response(400);
        }
        final scopes = requested.cast<String>().toSet();
        if (scopes.contains('host.agent') && scopes.length != 1) {
          return Response(400);
        }
        final displayName = await store.displayNameFor(identity);
        final issued = await store.issue(
          identity.userIdentifier,
          access.mode,
          scopes.contains('admin') ? adminScopes : scopes,
          name: label,
          displayName: displayName,
          parentSession: identity.authId,
        );
        return _json({'token': issued.token, 'id': issued.id});
      }
      if (path == '/auth/api-keys/revoke') {
        await store.revoke(field('id'));
        return _json({'ok': true});
      }
      return Response(404);
    } on AuthReject catch (e) {
      return Response(e.status);
    } on MaxBodySizeExceeded {
      return Response(413);
    } on FormatException {
      return Response(400);
    } on Object {
      // Neither upstream bodies nor SQL error details belong in web responses.
      return Response(500);
    }
  }
}
