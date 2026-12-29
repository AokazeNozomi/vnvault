import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;

/// Same-origin Web artwork loader. Uses the browser's HttpOnly session cookie
/// automatically and rejects non-same-origin URLs to honor `img-src 'self'`.
class ArtworkClient {
  ArtworkClient({
    this.serverOrigin,
    this.bearerToken,
    this._httpClient,
  });

  static const maxBytes = 12 * 1024 * 1024;
  final Uri? serverOrigin;
  final String? Function()? bearerToken;
  final http.Client? _httpClient;
  http.Client? _ownedClient;
  bool _closed = false;
  bool get closed => _closed;

  ImageProvider image(Uri url, {Object? cacheKey}) =>
      _Artwork(this, url, cacheKey);

  Future<Uint8List> load(Uri url) async {
    final base = serverOrigin ?? Uri.base;
    final resolved = url.hasScheme ? url : base.resolveUri(url);
    if (_closed ||
        resolved.host.isEmpty ||
        resolved.userInfo.isNotEmpty ||
        resolved.hasFragment ||
        (resolved.scheme != 'https' &&
            !(resolved.scheme == 'http' &&
                (resolved.host == '127.0.0.1' ||
                    resolved.host == '::1' ||
                    resolved.host == 'localhost'))) ||
        resolved.origin != base.origin) {
      throw StateError('Artwork unavailable');
    }
    try {
      final client = _httpClient ?? (_ownedClient ??= http.Client());
      final request = http.Request('GET', resolved)..followRedirects = false;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      final contentLength = response.contentLength ?? -1;
      if (response.statusCode != 200 || contentLength > maxBytes) {
        await response.stream.listen(null, onError: (Object _) {}).cancel();
        throw StateError('Artwork unavailable');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 10))) {
        if (_closed || bytes.length + chunk.length > maxBytes) {
          throw StateError('Artwork unavailable');
        }
        bytes.add(chunk);
      }
      if (_closed || bytes.isEmpty) throw StateError('Artwork unavailable');
      return bytes.takeBytes();
    } on Object {
      throw StateError('Artwork unavailable');
    }
  }

  void close() {
    _closed = true;
    _ownedClient?.close();
    _ownedClient = null;
  }
}

class _Artwork extends ImageProvider<_Artwork> {
  const _Artwork(this.client, this.url, this.cacheKey);
  final ArtworkClient client;
  final Uri url;
  final Object? cacheKey;

  @override
  Future<_Artwork> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Artwork key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _decode(decode), scale: 1);

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    try {
      final bytes = await client.load(url);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      if (client.closed) {
        buffer.dispose();
        throw StateError('Artwork unavailable');
      }
      final codec = await decode(buffer);
      if (!client.closed) return codec;
      codec.dispose();
    } on Object {
      // The image provider reports only a sanitized failure.
    }
    throw StateError('Artwork unavailable');
  }

  @override
  int get hashCode => Object.hash(client, url, cacheKey);
  @override
  bool operator ==(Object other) =>
      other is _Artwork &&
      client == other.client &&
      url == other.url &&
      cacheKey == other.cacheKey;
  @override
  String toString() => 'Library artwork';
}
