import 'dart:io';

import '../../validation.dart';
import 'build_manifest.dart';
import 'install_storage.dart';

/// Resumable, hash-verified single-part downloader with bounded retry handling.
final class PartDownloader {
  const PartDownloader({
    required this.storage,
    required this.webBase,
    required this.authorization,
  });

  final InstallStorage storage;
  final Uri webBase;
  final Future<String?> Function() authorization;

  Future<void> fetch(
    HttpClient client,
    String version,
    int index,
    BuildPart part,
    File cache,
    void Function() check,
    void Function(int) progress,
  ) async {
    final origin = validateSecureOrigin(webBase);
    final url = origin.replace(
      pathSegments: [
        ...origin.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'v1',
        'files',
        version,
        '$index',
      ],
    );
    if (part.size == 0) {
      if (await cache.exists()) await cache.delete();
      await cache.create(exclusive: true);
      return;
    }
    var retries = 0;
    while (true) {
      check();
      await storage.guardPath(cache.parent, cache.path);
      var start = await cache.exists() ? await cache.length() : 0;
      if (start >= part.size) {
        await cache.delete();
        start = 0;
      }
      final credential = await authorization();
      if (credential == null || credential.isEmpty) {
        throw StateError('Credentials required');
      }
      await storage.guardPath(cache.parent, cache.path);
      final request = await client.getUrl(url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, credential);
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.ifMatchHeader, '"${part.hash}"');
      if (start > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode == 429 && retries++ < 2) {
        final seconds = int.tryParse(
          response.headers.value(HttpHeaders.retryAfterHeader) ?? '',
        );
        if (seconds == null || seconds < 0 || seconds > 60) {
          throw const HttpException('Download throttled');
        }
        await response.timeout(const Duration(seconds: 30)).drain<void>();
        for (var i = 0; i < seconds; i++) {
          check();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        continue;
      }
      if (response.statusCode == 200) {
        start = 0;
      } else if (response.statusCode != 206 ||
          response.headers.value(HttpHeaders.contentRangeHeader) !=
              'bytes $start-${part.size - 1}/${part.size}') {
        throw HttpException('Download refused (${response.statusCode})');
      }
      if (response.contentLength >= 0 &&
          response.contentLength != part.size - start) {
        throw const HttpException('Incorrect response size');
      }
      var received = start;
      await storage.paths.verify();
      await storage.guardPath(cache.parent, cache.path);
      final sink = cache.openWrite(
        mode: start == 0 ? FileMode.write : FileMode.append,
      );
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 30)).map((chunk) {
            check();
            if (chunk.length > part.size - received) {
              throw const HttpException('Exceeded file size');
            }
            received += chunk.length;
            progress(received);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (received != part.size) throw const HttpException('Incomplete file');
      await storage.guardPath(cache.parent, cache.path);
      if (await isVerifiedPart(cache, part, check)) return;
      await cache.delete();
      if (start == 0) break;
    }
    throw const FormatException('Download failed verification');
  }
}
