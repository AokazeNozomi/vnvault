import 'dart:convert';

import 'package:serverpod/serverpod.dart';

import '../filesystem/random_token.dart';
import 'access.dart';
import 'http_auth.dart';
import 'store.dart';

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
      if (access.machineToken(request) != null) {
        final valid = await access.authorize(session, request);
        return Response(valid == null ? 401 : 403);
      }
      final path = request.url.path;
      final store = AuthStore(session, access.policyId);
      final old = authCookie(request, access.sessionCookieName);
      final oidc = access.oidc;
      if (request.method == Method.get && oidc != null) {
        if (path == '/auth/oidc/login') {
          final binding = randomBase64UrlToken();
          final url = await oidc.start(store, binding);
          return _redirect(url, [
            cookie(access.bindingCookieName, binding, seconds: 300),
          ]);
        }
        if (path == '/auth/oidc/callback') {
          final binding = authCookie(request, access.bindingCookieName);
          if (binding == null) return Response(401);
          final identity = await oidc.complete(
            store,
            binding,
            request.url.queryParametersAll,
          );
          final granted = identityScopes(
            identity.groups,
            access.allowedGroups,
            access.adminGroups,
          );
          await store.logout(old);
          final credential = await store.issue(
            identity.owner,
            access.mode,
            granted,
          );
          return _redirect(access.origin.resolve('/'), [
            cookie(access.sessionCookieName, credential.token),
            cookie(access.bindingCookieName, '', seconds: 0),
          ]);
        }
      }

      final identity = await access.authorize(session, request);
      final admin = identity?.scopes.contains(const Scope('admin')) ?? false;
      if (request.method == Method.get) {
        if (path == '/auth/status') {
          return _json({
            'mode': access.mode,
            'setupRequired':
                access.mode == 'local' && await store.admin() == null,
            'authenticated': identity != null,
            'admin': admin,
            'user': identity?.userIdentifier,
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

      if (path == '/auth/logout') {
        await store.logout(old);
        final redirect = await oidc?.logout();
        return _json(
          {'ok': true, if (redirect != null) 'redirect': redirect.toString()},
          cookies: [cookie(access.sessionCookieName, '', seconds: 0)],
        );
      }
      if (access.mode == 'local' &&
          const {
            '/auth/setup',
            '/auth/login',
            '/auth/password',
          }.contains(path)) {
        final String owner;
        final String hash;
        final password = field('password');
        if (path == '/auth/password') {
          if (identity == null) return Response(401);
          owner = identity.userIdentifier;
          hash = await store.changePassword(
            owner,
            field('currentPassword'),
            password,
          );
        } else {
          final name = field('username');
          if (path == '/auth/setup') {
            hash = await store.setup(name, password);
          } else {
            hash = await store.login(name, password);
          }
          owner = 'local:$name';
        }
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
        final issued = await store.issue(
          identity.userIdentifier,
          access.mode,
          scopes.contains('admin') ? adminScopes : scopes,
          name: label,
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
