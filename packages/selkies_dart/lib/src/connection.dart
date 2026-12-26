import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

/// A one-shot handle for aborting a pending WebSocket or signaling upgrade.
/// After attachment, close the returned session to release control.
final class SelkiesConnectionAttempt {
  HttpClient? _pending;
  bool _started = false;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _pending?.close(force: true);
    _pending = null;
  }

  void _start(HttpClient client) {
    if (_cancelled) throw const WebSocketException('Connection cancelled');
    if (_started) throw StateError('Use a new connection attempt');
    _started = true;
    _pending = client;
  }

  void _clear(HttpClient client) {
    if (identical(_pending, client)) _pending = null;
  }

  // Cancellation can win the race after the HTTP connection has been
  // detached. Never send SETTINGS, audio commands or HELLO in that case.
  void _check(WebSocket socket) {
    if (!_cancelled) return;
    unawaited(socket.close().catchError((Object _) {}));
    throw const WebSocketException('Connection cancelled');
  }
}

/// A WebSocket upgrade must never forward credentials to a redirect target.
final class _UpgradeClient implements HttpClient {
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  @override
  Duration get idleTimeout => client.idleTimeout;
  @override
  set idleTimeout(Duration value) => client.idleTimeout = value;

  @override
  Duration? get connectionTimeout => client.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;

  @override
  int? get maxConnectionsPerHost => client.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => client.maxConnectionsPerHost = value;

  @override
  bool get autoUncompress => client.autoUncompress;
  @override
  set autoUncompress(bool value) => client.autoUncompress = value;

  @override
  String? get userAgent => client.userAgent;
  @override
  set userAgent(String? value) => client.userAgent = value;

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) async {
    final request = await client.open(method, host, port, path);
    request.followRedirects = false;
    return request;
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => client.authenticate = f;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => client.addCredentials(url, realm, credentials);

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => client.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => client.findProxy = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => client.authenticateProxy = f;

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => client.addProxyCredentials(host, port, realm, credentials);

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => client.badCertificateCallback = callback;

  @override
  set keyLog(dynamic Function(String line)? callback) =>
      client.keyLog = callback;

  @override
  void close({bool force = false}) => client.close(force: force);
}

Future<WebSocket> upgradeSelkiesSocket(
  Uri endpoint, {
  required SelkiesAuth auth,
  bool tokenInProtocol = true,
  required SelkiesConnectionAttempt? attempt,
}) async {
  validateSelkiesEndpoint(endpoint);
  validateSelkiesAuth(auth);
  final client = _UpgradeClient();
  try {
    attempt?._start(client.client);
    final connectFuture = WebSocket.connect(
      endpoint.toString(),
      customClient: client,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: 8 * 1024 * 1024,
      protocols: switch (auth) {
        SelkiesTokenAuth(:final token) when tokenInProtocol => [
          'selkies',
          'selkies.token.${base64Url.encode(utf8.encode(token)).replaceAll('=', '')}',
        ],
        _ => null,
      },
      headers: {
        if (auth case SelkiesBasicAuth(:final username, :final password))
          HttpHeaders.authorizationHeader:
              'Basic ${base64.encode(utf8.encode('$username:$password'))}',
      },
    );
    final WebSocket socket;
    try {
      socket = await connectFuture.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // If the upgrade detaches right after the timeout fires, close it.
      unawaited(
        connectFuture.then(
          (lateSocket) => lateSocket.close().catchError((Object _) {}),
          onError: (Object _) {},
        ),
      );
      rethrow;
    }
    if (tokenInProtocol &&
        auth is SelkiesTokenAuth &&
        socket.protocol != 'selkies') {
      unawaited(socket.close().catchError((Object _) {}));
      throw const WebSocketException('Secure protocol unavailable');
    }
    attempt?._check(socket);
    return socket;
  } finally {
    attempt?._clear(client.client);
    client.client.close(force: true);
  }
}
