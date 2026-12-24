import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// One network lifetime per connection. No cookies, redirects or disk cache.
class ArtworkClient {
  static const maxBytes = 12 * 1024 * 1024;
  HttpClient? _client;
  bool _closed = false;
  bool get closed => _closed;

  ImageProvider image(Uri url) => _Artwork(this, url);

  Future<Uint8List> load(Uri url) async {
    if (_closed ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasFragment ||
        (url.scheme != 'https' &&
            !(url.scheme == 'http' &&
                (url.host == '127.0.0.1' || url.host == '::1')))) {
      throw StateError('Artwork unavailable');
    }
    HttpClientRequest? request;
    try {
      final http = _client ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 8)
        ..maxConnectionsPerHost = 4;
      request = await http.getUrl(url);
      if (_closed) throw StateError('Artwork unavailable');
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > maxBytes) {
        await response.listen(null, onError: (Object _) {}).cancel();
        throw StateError('Artwork unavailable');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        if (_closed || bytes.length + chunk.length > maxBytes) {
          throw StateError('Artwork unavailable');
        }
        bytes.add(chunk);
      }
      if (_closed || bytes.isEmpty) throw StateError('Artwork unavailable');
      return bytes.takeBytes();
    } on Object {
      request?.abort();
      // Socket and image exceptions can contain a private URL or hostname.
      throw StateError('Artwork unavailable');
    }
  }

  void close() {
    _closed = true;
    _client?.close(force: true);
    _client = null;
  }
}

/// Sharing requires the same connection as well as the same reviewed image.
class _Artwork extends ImageProvider<_Artwork> {
  const _Artwork(this.client, this.url);
  final ArtworkClient client;
  final Uri url;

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
  int get hashCode => Object.hash(client, url);
  @override
  bool operator ==(Object other) =>
      other is _Artwork && client == other.client && url == other.url;
  @override
  String toString() => 'Library artwork';
}
