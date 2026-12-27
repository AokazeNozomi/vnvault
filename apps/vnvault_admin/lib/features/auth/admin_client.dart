import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/json.dart';
import '../../core/operations.dart';
import '../extensions/extensions_model.dart';
import '../keys/keys_model.dart';
import '../library/library_model.dart';
import '../stores/stores_model.dart';
import 'auth_model.dart';

export '../../core/operations.dart' show AdminError;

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
  Client? _rpc;

  Client get _client => _rpc ??= Client(
    origin.resolve('/api/rpc/').toString(),
    httpClientOverride: _transport,
    connectionTimeout: const Duration(minutes: 10),
  );

  void close() {
    final rpc = _rpc;
    if (rpc != null) {
      rpc.close();
    } else {
      _transport.close();
    }
  }

  Future<Json> _auth(String path, [Json? body]) async {
    final uri = origin.resolve('/auth/$path');
    final response =
        await (body == null
                ? _transport.get(uri, headers: {'cache-control': 'no-store'})
                : _transport.post(uri, body: utf8.encode(jsonEncode(body))))
            .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AdminError(response.statusCode);
    }
    if (response.bodyBytes.isEmpty) return {};
    return decodeJsonObject(utf8.decode(response.bodyBytes));
  }

  Future<AuthStatus> status() async =>
      AuthStatus.fromJson(await _auth('status'));

  Future<void> login(bool setup, String name, String password) async {
    await _auth(setup ? 'setup' : 'login', {
      'username': name,
      'password': password,
    });
  }

  Future<LogoutResult> logout() async =>
      LogoutResult.fromJson(await _auth('logout', {}));

  Future<ApiKeyList> keys() async =>
      ApiKeyList.fromJson(await _auth('api-keys'));

  Future<CreatedApiKey> createKey(String name, Set<Permission> scopes) async =>
      CreatedApiKey.fromJson(
        await _auth('api-keys', {
          'name': name,
          'scopes': scopes.map((p) => p.scope).toList(),
        }),
      );

  Future<void> revoke(String id) async {
    await _auth('api-keys/revoke', {'id': id});
  }

  Future<List<LibraryEntry>> page(int offset) =>
      _client.library.list(offset: offset);

  Future<Json> _json(Future<String> response) async =>
      decodeJsonObject(await response);

  Future<Json> execute(Operation action, [Json payload = const {}]) =>
      _json(_client.admin.execute(action.name, jsonEncode(payload)));

  Future<TitleDetails> details(int id) async =>
      TitleDetails.fromJson(await _json(_client.library.details(id)));

  Future<ExtensionCatalog> extensions() async =>
      ExtensionCatalog.fromJson(await _json(_client.extension.catalog()));

  Future<RepositoryCatalog> repository(String url) async =>
      RepositoryCatalog.fromJson(
        await _json(_client.extension.repository(url)),
      );

  Future<StoreUploads> uploads(
    String id,
    String product, {
    String account = defaultStoreAccountId,
  }) async => StoreUploads.fromJson(
    await _json(
      _client.extension.invoke(
        id,
        'uploads',
        jsonEncode({
          'id': product,
          if (account != defaultStoreAccountId) 'account': account,
        }),
      ),
    ),
  );

  Future<MetadataSearchResult> searchMetadata(
    String provider,
    String query,
    int page,
  ) async => MetadataSearchResult.fromJson(
    await _json(
      _client.extension.invoke(
        provider,
        'search',
        jsonEncode({'query': query, 'page': page}),
      ),
    ),
  );

  Future<MetadataRecordDetails> lookupMetadata(
    String provider,
    String id,
  ) async => MetadataRecordDetails.fromJson(
    await _json(
      _client.extension.invoke(provider, 'details', jsonEncode({'id': id})),
    ),
  );

  Future<StoreCatalog> catalog(
    String id,
    int page, {
    bool sync = false,
    String account = defaultStoreAccountId,
  }) async => StoreCatalog.fromJson(
    await _json(
      _client.extension.invoke(
        id,
        sync ? 'refresh' : 'cached',
        jsonEncode({
          'page': page,
          if (account != defaultStoreAccountId) 'account': account,
        }),
      ),
    ),
  );
}
