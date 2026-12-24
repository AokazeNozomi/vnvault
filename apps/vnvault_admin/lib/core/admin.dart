import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:vnvault_client/vnvault_client.dart';

typedef Json = Map<String, dynamic>;

extension Fields on Json {
  List<Json> rows(String name) =>
      (this[name] as List<dynamic>? ?? const []).cast<Json>();
  String field(String name, [String fallback = '']) =>
      this[name]?.toString() ?? fallback;
}

enum Operation {
  overview,
  installApproved,
  credentialApproved,
  rescan,
  match,
  override,
  import,
  patches,
  compose,
  detach,
  stop,
  download,
  queueDownloads,
  cancelDownload,
  retryDownload,
  inbox,
  verifyStaged,
  removeStaged,
}

enum Permission {
  read('library.read', 'Browse titles'),
  download('library.download', 'Download files'),
  saves('saves.write', 'Manage saves'),
  sessions('sessions.control', 'Control sessions'),
  admin('admin', 'Administer server (all user permissions)'),
  host('host.agent', 'Run streaming host (exclusive)');

  const Permission(this.scope, this.label);
  final String scope;
  final String label;
}

class AdminError implements Exception {
  const AdminError(this.status);
  final int status;
}

/// Keep all credentials on the serving origin, including on HTTP redirects.
class _Transport extends http.BaseClient {
  _Transport(this.origin, this.inner, this.onExpired);
  final Uri origin;
  final http.Client inner;
  final void Function() onExpired;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.origin != origin.origin) throw const AdminError(403);
    request.followRedirects = false;
    if (request.method == 'POST') {
      request.headers['content-type'] = 'application/json; charset=utf-8';
    }
    final response = await inner.send(request);
    if (response.statusCode == 401 &&
        request.url.path != '/auth/status' &&
        request.url.path != '/auth/login' &&
        request.url.path != '/auth/setup') {
      scheduleMicrotask(onExpired);
    }
    return response;
  }

  @override
  void close() => inner.close();
}

class Admin {
  Admin(
    this.origin, {
    required void Function() onExpired,
    http.Client? httpClient,
  }) : _transport = _Transport(origin, httpClient ?? http.Client(), onExpired);
  final Uri origin;
  final _Transport _transport;
  late final _rpc = Client(
    origin.resolve('/api/rpc/').toString(),
    httpClientOverride: _transport,
    connectionTimeout: const Duration(minutes: 10),
  );

  void close() => _rpc.close();

  Future<Json> _auth(String path, [Json? body]) async {
    final uri = origin.resolve('/auth/$path');
    final response =
        await (body == null
                ? _transport.get(uri, headers: {'cache-control': 'no-store'})
                : _transport.post(
                    uri,
                    headers: {'content-type': 'application/json'},
                    body: utf8.encode(jsonEncode(body)),
                  ))
            .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AdminError(response.statusCode);
    }
    if (response.bodyBytes.isEmpty) return {};
    return jsonDecode(utf8.decode(response.bodyBytes)) as Json;
  }

  Future<Json> status() => _auth('status');
  Future<Json> login(bool setup, String name, String password) => _auth(
    setup ? 'setup' : 'login',
    {'username': name, 'password': password},
  );
  Future<Json> logout() => _auth('logout', {});
  Future<Json> keys() => _auth('api-keys');
  Future<Json> createKey(String name, Set<Permission> scopes) => _auth(
    'api-keys',
    {'name': name, 'scopes': scopes.map((p) => p.scope).toList()},
  );
  Future<Json> revoke(String id) => _auth('api-keys/revoke', {'id': id});

  Future<List<LibraryEntry>> page(int offset) =>
      _rpc.library.list(offset: offset);

  Future<Json> _json(Future<String> response) async =>
      jsonDecode(await response) as Json;

  Future<Json> execute(Operation action, [Json payload = const {}]) =>
      _json(_rpc.admin.execute(action.name, jsonEncode(payload)));
  Future<Json> details(int id) => _json(_rpc.library.details(id));
  Future<Json> extensions() => _json(_rpc.extension.catalog());
  Future<Json> repository(String url) => _json(_rpc.extension.repository(url));
  Future<Json> configure(String id, String action) =>
      _json(_rpc.extension.configure(id, action));
  Future<Json> uploads(String id, String product) =>
      _json(_rpc.extension.invoke(id, 'uploads', jsonEncode({'id': product})));
  Future<Json> searchMetadata(String provider, String query, int page) => _json(
    _rpc.extension.invoke(
      provider,
      'search',
      jsonEncode({'query': query, 'page': page}),
    ),
  );
  Future<Json> lookupMetadata(String provider, String id) =>
      _json(_rpc.extension.invoke(provider, 'details', jsonEncode({'id': id})));
  Future<Json> catalog(String id, int page, {bool sync = false}) => _json(
    _rpc.extension.invoke(
      id,
      sync ? 'refresh' : 'cached',
      jsonEncode({'page': page}),
    ),
  );
}
