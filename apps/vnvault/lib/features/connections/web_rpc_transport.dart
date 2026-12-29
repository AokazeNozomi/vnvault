import 'dart:async';

import 'package:http/http.dart' as http;

import '../../ui/admin_error.dart';

/// Keeps Web RPC calls same-origin, disables redirects, enforces the
/// `application/json` content type required by `LibraryAccess`, and
/// notifies the auth layer when the browser session expires (401).
final class WebRpcTransport extends http.BaseClient {
  WebRpcTransport({
    required this.origin,
    http.Client? inner,
    this.onUnauthorized,
  }) : _inner = inner ?? http.Client();

  final Uri origin;
  final http.Client _inner;
  final void Function()? onUnauthorized;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.origin != origin.origin) {
      throw const AdminStatusError(403);
    }
    request.followRedirects = false;
    if (request.method == 'POST') {
      request.headers['content-type'] = 'application/json; charset=utf-8';
    }
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      final handler = onUnauthorized;
      if (handler != null) scheduleMicrotask(handler);
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
