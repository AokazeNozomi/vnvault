import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import '../domain/types.dart';

final class _Interrupted implements Exception {}

/// Typed non-success HTTP status from an upstream provider, safe to inspect
/// without exposing response bodies, headers, or URLs.
final class UpstreamHttpException implements Exception {
  const UpstreamHttpException(this.statusCode);
  final int statusCode;

  @override
  String toString() => 'Upstream HTTP $statusCode';
}

/// DNS must resolve to public addresses. Connect to the checked address
/// directly, then negotiate TLS against the original hostname.
class ProviderTransport {
  static bool publicAddress(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 16) {
      return bytes[0] & 0xe0 == 0x20 &&
          !(bytes[0] == 0x20 &&
              (bytes[1] == 2 ||
                  bytes[1] == 1 &&
                      (bytes[2] < 2 || bytes[2] == 0x0d && bytes[3] == 0xb8)));
    }
    return !(bytes[0] == 0 ||
        bytes[0] == 10 ||
        bytes[0] == 127 ||
        bytes[0] >= 224 ||
        bytes[0] == 100 && (64 <= bytes[1] && bytes[1] <= 127) ||
        bytes[0] == 169 && bytes[1] == 254 ||
        bytes[0] == 172 && (16 <= bytes[1] && bytes[1] <= 31) ||
        bytes[0] == 192 && {0, 88, 168}.contains(bytes[1]) ||
        bytes[0] == 198 && {18, 19, 51}.contains(bytes[1]) ||
        bytes[0] == 203 && bytes[1] == 0 && bytes[2] == 113);
  }

  static const _allowedMethods = {'GET', 'POST', 'PATCH'};

  Future<T> _request<T>(
    Uri uri,
    String? body,
    String? authorization,
    Duration timeout,
    Future<T> Function(HttpClientResponse) consume, {
    String? method,
    int? fileOffset,
    ContentType? contentType,
    Map<String, String>? extraHeaders,
  }) async {
    final resolvedMethod = method ?? (body == null ? 'GET' : 'POST');
    if (!_allowedMethods.contains(resolvedMethod)) {
      throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');
    }
    final client = HttpClient()
      ..autoUncompress = fileOffset == null && !uri.path.endsWith('.json.gz')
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
    // A forced socket close also waits for the consumer to finish closing
    // its file handle before the staging directory can be removed.
    var timedOut = false;
    final expiry = Timer(timeout, () {
      timedOut = true;
      client.close(force: true);
    });
    try {
      final request = await client.openUrl(resolvedMethod, uri);
      request.followRedirects = false;
      if (fileOffset != null) {
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (fileOffset > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$fileOffset-');
        }
      }
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'AokazeNozomi/VNVault/0.1 (https://github.com/AokazeNozomi/vnvault)',
      );
      if (authorization != null && authorization.startsWith('Steam ')) {
        request.headers.set('x-webapi-key', authorization.substring(6));
      } else if (authorization != null) {
        request.headers.set(HttpHeaders.authorizationHeader, authorization);
      }
      if (extraHeaders != null) {
        for (final entry in extraHeaders.entries) {
          final lower = entry.key.toLowerCase();
          if (lower == HttpHeaders.authorizationHeader ||
              lower == 'x-webapi-key' ||
              lower == HttpHeaders.userAgentHeader ||
              lower == HttpHeaders.cookieHeader) {
            continue;
          }
          request.headers.set(entry.key, entry.value);
        }
      }
      if (body != null) {
        request.headers.contentType = contentType ?? ContentType.json;
        final bytes = utf8.encode(body);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      return await consume(
        await request.close().timeout(const Duration(seconds: 25)),
      );
    } on _Interrupted {
      rethrow;
    } on UpstreamHttpException {
      rethrow;
    } on DownloadFailureException {
      rethrow;
    } on TimeoutException {
      throw const DownloadFailureException(DownloadFailureReason.timeout);
    } on Object {
      if (timedOut) {
        throw const DownloadFailureException(DownloadFailureReason.timeout);
      }
      throw StateError('Upstream request denied or unsuccessful');
    } finally {
      expiry.cancel();
      client.close(force: true);
    }
  }

  static Stream<List<int>> _bounded(
    HttpClientResponse response,
    int limit, {
    bool quotaError = false,
  }) {
    if (response.contentLength > limit) {
      throw quotaError
          ? const DownloadFailureException(DownloadFailureReason.quotaExceeded)
          : StateError('Body too large');
    }
    var received = 0;
    return response.timeout(const Duration(seconds: 12)).map((bytes) {
      received += bytes.length;
      if (received > limit) {
        throw quotaError
            ? const DownloadFailureException(
                DownloadFailureReason.quotaExceeded,
              )
            : StateError('Body too large');
      }
      return bytes;
    });
  }

  /// Only the account API receives the account credential. The caller checks
  /// the returned HTTPS destination against its separate CDN allowlist.
  Future<Uri> resolveDownload(Uri uri, {required String authorization}) =>
      _request(uri, null, authorization, const Duration(seconds: 25), (
        response,
      ) async {
        if (response.statusCode == HttpStatus.unauthorized) {
          throw const UpstreamHttpException(HttpStatus.unauthorized);
        }
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (!{301, 302, 303, 307, 308}.contains(response.statusCode) ||
            location == null ||
            location.length > 8192) {
          throw StateError('Missing signed destination');
        }
        return Uri.parse(location);
      });

  static const _allowedArtworkMimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  /// Validates the HTTP status and MIME type of an upstream artwork response.
  /// Non-200 status errors are reported as [UpstreamHttpException] first so
  /// callers (such as Steam capsule fallback) can handle 404 distinctly.
  static void checkArtworkResponse(int statusCode, String? mimeType) {
    if (statusCode != HttpStatus.ok) {
      throw UpstreamHttpException(statusCode);
    }
    if (!_allowedArtworkMimeTypes.contains(mimeType)) {
      throw StateError('Invalid artwork response');
    }
  }

  /// Resolves and vets an HTTP redirect response for artwork requests.
  /// Returns the approved target [Uri], or `null` when [statusCode] is not a
  /// redirect or [allowRedirect] is not provided.
  static Uri? resolveArtworkRedirect(
    Uri current,
    int statusCode,
    String? location, {
    required int hop,
    required int maxRedirects,
    required bool Function(Uri target)? allowRedirect,
  }) {
    if (allowRedirect == null ||
        !const {301, 302, 303, 307, 308}.contains(statusCode)) {
      return null;
    }
    if (hop >= maxRedirects) {
      throw StateError('Too many redirects');
    }
    if (location == null || location.isEmpty || location.length > 8192) {
      throw StateError('Invalid redirect');
    }
    final parsed = Uri.tryParse(location);
    if (parsed == null) {
      throw StateError('Invalid redirect');
    }
    final target = current.resolveUri(parsed);
    if (!allowRedirect(target)) {
      throw StateError('Redirect denied');
    }
    return target;
  }

  /// Fetch a small artwork rendition using the same vetted TLS connection as
  /// provider requests. Artwork servers never receive an API credential.
  /// When [allowRedirect] is supplied, follows up to [maxRedirects] redirects
  /// only when [allowRedirect] approves the resolved target URI.
  Future<List<int>> artwork(
    Uri uri, {
    required int limit,
    bool Function(Uri target)? allowRedirect,
    int maxRedirects = 3,
  }) async {
    var current = uri;
    for (var hop = 0; ; hop++) {
      final result = await _request<({List<int>? bytes, Uri? redirect})>(
        current,
        null,
        null,
        const Duration(seconds: 20),
        (response) async {
          if (allowRedirect != null &&
              const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
            final location = response.headers.value(HttpHeaders.locationHeader);
            await response.listen(null, onError: (Object _) {}).cancel();
            final target = resolveArtworkRedirect(
              current,
              response.statusCode,
              location,
              hop: hop,
              maxRedirects: maxRedirects,
              allowRedirect: allowRedirect,
            );
            return (bytes: null, redirect: target);
          }
          checkArtworkResponse(
            response.statusCode,
            response.headers.contentType?.mimeType,
          );
          final bytes = <int>[];
          await for (final chunk in _bounded(response, limit)) {
            bytes.addAll(chunk);
          }
          return (bytes: bytes, redirect: null);
        },
      );
      if (result.bytes != null) return result.bytes!;
      current = result.redirect!;
    }
  }

  Future<({int statusCode, String body})> readWithStatus(
    Uri uri, {
    required Set<int> acceptedStatuses,
    String? method,
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) => _request(
    uri,
    body,
    authorization,
    const Duration(seconds: 25),
    (response) async {
      if (!acceptedStatuses.contains(response.statusCode)) {
        throw UpstreamHttpException(response.statusCode);
      }
      final stream = _bounded(response, limit);
      final bytes = uri.path.endsWith('.json.gz')
          ? inflateDump(stream, limit)
          : stream;
      return (
        statusCode: response.statusCode,
        body: await bytes.transform(utf8.decoder).join(),
      );
    },
    method: method,
    contentType: contentType,
    extraHeaders: headers,
  );

  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) async => (await readWithStatus(
    uri,
    acceptedStatuses: body == null
        ? const {HttpStatus.ok}
        : const {HttpStatus.ok, HttpStatus.created},
    body: body,
    authorization: authorization,
    contentType: contentType,
    headers: headers,
    limit: limit,
  )).body;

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
  /// When [expectedHash] is omitted for live authenticated downloads, compute
  /// the streaming SHA-256 after transfer and rename into `<computedDigest>`.
  Future<File> download(
    Uri uri,
    String? expectedHash,
    Directory stage, {
    String? authorization,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
  }) async {
    if (expectedHash != null && !isSha256Hex(expectedHash)) {
      throw const FormatException('Invalid hash');
    }
    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    void report(DownloadProgress progress) {
      try {
        onProgress?.call(progress);
      } on Object {
        // Progress listeners must never break a transfer.
      }
    }

    checkCancelled();
    final folder = await stage.createTemp('store-');
    final file = File('${folder.path}/${expectedHash ?? 'pending.part'}');
    File? finalFile;
    try {
      // Keep partial bytes only for this authorized operation. A retry must
      // start at the exact byte offset and serve the rest of the same size.
      final elapsed = Stopwatch()..start();
      final throttle = Stopwatch()..start();
      var offset = 0;
      var received = 0;
      var total = -1;
      void emitDownload({bool force = false}) {
        if (!force && throttle.elapsedMilliseconds < 200) return;
        throttle.reset();
        report(
          DownloadProgress(
            phase: DownloadPhase.downloading,
            downloadedBytes: received,
            totalBytes: total > 0 ? total : null,
            fraction: total > 0 ? (received / total).clamp(0.0, 1.0) : null,
          ),
        );
      }

      for (var attempt = 1; ; attempt++) {
        checkCancelled();
        final remaining = const Duration(hours: 4) - elapsed.elapsed;
        if (remaining <= Duration.zero) {
          throw const DownloadFailureException(DownloadFailureReason.timeout);
        }
        try {
          await _request<void>(uri, null, authorization, remaining, (
            response,
          ) async {
            final encoding = response.headers.value(
              HttpHeaders.contentEncodingHeader,
            );
            if (encoding != null && encoding != 'identity') {
              throw StateError('Unexpected content encoding');
            }
            if (offset == 0) {
              if (response.statusCode != 200) {
                throw StateError('Unexpected status');
              }
              total = response.contentLength;
              if (total > maxDownloadBytes) {
                throw const DownloadFailureException(
                  DownloadFailureReason.quotaExceeded,
                );
              }
            } else {
              final range = response.headers.value(
                HttpHeaders.contentRangeHeader,
              );
              if (response.statusCode != 206 ||
                  total <= offset ||
                  (response.contentLength >= 0 &&
                      response.contentLength != total - offset) ||
                  range != 'bytes $offset-${total - 1}/$total') {
                throw StateError('Unexpected resume response');
              }
            }
            received = offset;
            emitDownload(force: true);
            // Write with backpressure and keep socket errors separate from
            // file errors. A failed IOSink.addStream also fails close(),
            // which would hide the original retryable transport exception.
            final out = await file.open(mode: FileMode.append);
            try {
              final bytes = _bounded(
                response,
                (total < 0 ? maxDownloadBytes : total) - offset,
                quotaError: total < 0,
              );
              await for (final chunk in bytes) {
                checkCancelled();
                await out.writeFrom(chunk);
                received += chunk.length;
                emitDownload();
              }
            } on HttpException {
              throw _Interrupted();
            } on SocketException {
              throw _Interrupted();
            } on TimeoutException {
              throw _Interrupted();
            } finally {
              await out.close();
            }
            if (total > 0 && await file.length() < total) throw _Interrupted();
          }, fileOffset: offset);
          break;
        } on _Interrupted {
          final next = await file.length();
          if (attempt >= 3 || next <= offset || next >= total) {
            throw StateError('Incomplete transfer');
          }
          offset = next;
          received = next;
        }
      }
      emitDownload(force: true);
      checkCancelled();
      final fileSize = await file.length();
      var hashed = 0;
      throttle.reset();
      void emitVerify({bool force = false}) {
        if (!force && throttle.elapsedMilliseconds < 200) return;
        throttle.reset();
        report(
          DownloadProgress(
            phase: DownloadPhase.verifying,
            downloadedBytes: hashed,
            totalBytes: fileSize > 0 ? fileSize : null,
            fraction: fileSize > 0 ? (hashed / fileSize).clamp(0.0, 1.0) : null,
          ),
        );
      }

      emitVerify(force: true);
      final digest = await sha256
          .bind(
            file.openRead().map((chunk) {
              checkCancelled();
              hashed += chunk.length;
              emitVerify();
              return chunk;
            }),
          )
          .single;
      emitVerify(force: true);
      final computed = digest.toString();
      if (expectedHash != null && computed != expectedHash) {
        throw StateError('Product digest mismatch');
      }
      checkCancelled();
      if (expectedHash == null) {
        final target = File('${folder.path}/$computed');
        finalFile = await file.rename(target.path);
        return finalFile;
      }
      return file;
    } catch (_) {
      if (finalFile != null && await finalFile.exists()) {
        await finalFile.delete();
      }
      if (await file.exists()) await file.delete();
      if (await folder.exists()) await folder.delete();
      rethrow;
    }
  }
}
