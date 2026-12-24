import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// DNS must resolve to public addresses. Connect to the checked address
/// directly, then negotiate TLS against the original hostname.
class ProviderTransport {
  static bool publicAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 16) {
      return b[0] & 0xe0 == 0x20 &&
          !(b[0] == 0x20 &&
              (b[1] == 2 ||
                  b[1] == 1 && (b[2] < 2 || b[2] == 0x0d && b[3] == 0xb8)));
    }
    return !(b[0] == 0 ||
        b[0] == 10 ||
        b[0] == 127 ||
        b[0] >= 224 ||
        b[0] == 100 && (64 <= b[1] && b[1] <= 127) ||
        b[0] == 169 && b[1] == 254 ||
        b[0] == 172 && (16 <= b[1] && b[1] <= 31) ||
        b[0] == 192 && {0, 88, 168}.contains(b[1]) ||
        b[0] == 198 && {18, 19, 51}.contains(b[1]) ||
        b[0] == 203 && b[1] == 0 && b[2] == 113);
  }

  static void allow(Uri uri, Set<String> hosts) {
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        !hosts.contains(uri.host) ||
        InternetAddress.tryParse(uri.host) != null ||
        !RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}$').hasMatch(uri.host)) {
      throw const FormatException('Origin denied');
    }
  }

  Future<void> _read(
    Uri uri,
    String? body,
    String? authorization,
    int limit,
    Duration timeout,
    Future<void> Function(Stream<List<int>>) consume,
  ) async {
    final client = HttpClient()
      ..autoUncompress = !uri.path.endsWith('.json.gz')
      ..connectionTimeout = const Duration(seconds: 16)
      ..findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, _, _) async {
      final answers = await InternetAddress.lookup(uri.host)
          .timeout(const Duration(seconds: 10));
      if (answers.isEmpty || !answers.every(publicAddress)) {
        throw StateError('Non-public address');
      }
      final target = answers.firstWhere(
        (ip) => ip.type == InternetAddressType.IPv4,
        orElse: () => answers.first,
      );
      // A custom connectionFactory replaces HttpClient's TLS setup as well.
      // Keep the vetted IP for TCP and the original DNS name for SNI and
      // certificate verification. Do not write headers before TLS completes.
      final tcp = await Socket.startConnect(target, uri.port);
      Socket? connected;
      var cancelled = false;
      final handshake = tcp.socket.then((socket) async {
        if (cancelled) {
          socket.destroy();
          throw StateError('Connection cancelled');
        }
        connected = socket;
        try {
          final tls = await SecureSocket.secure(
            socket,
            host: uri.host,
          ).timeout(const Duration(seconds: 6));
          if (cancelled) {
            tls.destroy();
            throw StateError('Connection cancelled');
          }
          connected = tls;
          return tls;
        } catch (_) {
          socket.destroy();
          rethrow;
        }
      });
      return ConnectionTask.fromSocket(handshake, () {
        cancelled = true;
        if (connected == null) {
          tcp.cancel();
        } else {
          connected!.destroy();
        }
      });
    };
    try {
      await (() async {
        final request = await client.openUrl(
          body == null ? 'GET' : 'POST',
          uri,
        );
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'AokazeNozomi/VNVault/0.1 (https://github.com/AokazeNozomi/vnvault)',
        );
        if (authorization != null && authorization.startsWith('Steam ')) {
          request.headers.set('x-webapi-key', authorization.substring(6));
        } else if (authorization != null) {
          request.headers.set(HttpHeaders.authorizationHeader, authorization);
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          final bytes = utf8.encode(body);
          request.contentLength = bytes.length;
          request.add(bytes);
        }
        final response = await request.close();
        if (response.statusCode != 200 || response.contentLength > limit) {
          throw StateError('Invalid response');
        }
        var received = 0;
        await consume(
          response.timeout(const Duration(seconds: 12)).map((bytes) {
            received += bytes.length;
            if (received > limit) throw StateError('Body too large');
            return bytes;
          }),
        );
      })().timeout(timeout);
    } on Object {
      throw StateError('Upstream request denied or unsuccessful');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    int limit = 3 << 20,
  }) async {
    late String result;
    await _read(uri, body, authorization, limit, const Duration(seconds: 25), (
      stream,
    ) async {
      final bytes = uri.path.endsWith('.json.gz')
          ? inflateDump(stream, limit)
          : stream;
      result = await bytes.transform(utf8.decoder).join();
    });
    return result;
  }

  // Feed the decoder small chunks so even extreme compression cannot allocate
  // an unbounded amount of memory before the decoded-size check.
  static Stream<List<int>> inflateDump(
    Stream<List<int>> source,
    int limit,
  ) async* {
    Stream<List<int>> chunks() async* {
      await for (final chunk in source) {
        for (var start = 0; start < chunk.length; start += 1024) {
          final end = start + 1024;
          yield chunk.sublist(start, end < chunk.length ? end : chunk.length);
        }
      }
    }

    var remaining = limit;
    await for (final chunk in chunks().transform(gzip.decoder)) {
      remaining -= chunk.length;
      if (remaining < 0) {
        throw StateError('Decoded body too large');
      }
      yield chunk;
    }
  }

  /// Write a verified artifact under a private staging directory. No caller
  /// controlled filename, destination overwrite or executable invocation.
  Future<File> download(
    Uri uri,
    String hash,
    Directory stage, {
    String? authorization,
  }) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid hash');
    }
    final folder = await stage.createTemp('store-');
    final file = File('${folder.path}/$hash');
    try {
      await _read(
        uri,
        null,
        authorization,
        32 << 30,
        const Duration(hours: 4),
        (stream) async {
          final out = file.openWrite();
          try {
            await out.addStream(stream);
          } finally {
            await out.close();
          }
        },
      );
      if ((await sha256.bind(file.openRead()).single).toString() != hash) {
        throw StateError('Product digest mismatch');
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      await folder.delete();
      rethrow;
    }
  }
}
