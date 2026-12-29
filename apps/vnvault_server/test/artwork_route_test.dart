import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/generated/protocol.dart';
import 'package:vnvault_server/src/library/artwork_cache.dart';
import 'package:vnvault_server/src/library/artwork_route.dart';
import 'package:vnvault_server/src/library/cover.dart';

import 'support/test_folder.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

const _png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4];
const _jpeg = [0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46];
const _webp = [
  0x52, 0x49, 0x46, 0x46, // RIFF
  0x10, 0x00, 0x00, 0x00,
  0x57, 0x45, 0x42, 0x50, // WEBP
  0x56, 0x50, 0x38, 0x20,
];
const _gif = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0];

class _FakeRequest implements Request {
  _FakeRequest(this.url, {this.method = Method.get, Headers? headers})
    : headers = headers ?? Headers.empty();

  @override
  final Method method;
  @override
  final Uri url;
  @override
  final Headers headers;

  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

Request _request(
  String rawUrl, {
  Method method = Method.get,
  Headers? headers,
}) => _FakeRequest(
  Uri.parse(rawUrl),
  method: method,
  headers: headers,
);

void main() {
  final session = _FakeSession();
  final reader = AuthenticationInfo(
    'reader',
    {const Scope('library.read')},
    authId: 'reader',
  );
  final downloader = AuthenticationInfo(
    'dl',
    {const Scope('library.download')},
    authId: 'dl',
  );
  final admin = AuthenticationInfo(
    'admin',
    {const Scope('admin'), const Scope('library.read')},
    authId: 'admin',
  );

  group('ProviderTransport.checkArtworkResponse', () {
    test('throws UpstreamHttpException before MIME validation', () {
      expect(
        () => ProviderTransport.checkArtworkResponse(404, 'text/html'),
        throwsA(
          isA<UpstreamHttpException>().having(
            (e) => e.statusCode,
            'statusCode',
            404,
          ),
        ),
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(500, 'image/png'),
        throwsA(
          isA<UpstreamHttpException>().having(
            (e) => e.statusCode,
            'statusCode',
            500,
          ),
        ),
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(200, 'image/svg+xml'),
        throwsStateError,
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(200, null),
        throwsStateError,
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(200, 'image/png'),
        returnsNormally,
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(200, 'image/jpeg'),
        returnsNormally,
      );
      expect(
        () => ProviderTransport.checkArtworkResponse(200, 'image/webp'),
        returnsNormally,
      );
    });

    test('resolveArtworkRedirect follows vetted HTTPS targets and enforces hop limit', () {
      bool allowSteam(Uri target) =>
          target.scheme == 'https' &&
          const {
            'shared.cloudflare.steamstatic.com',
            'shared.steamstatic.com',
          }.contains(target.host);
      final source = Uri.https(
        'shared.cloudflare.steamstatic.com',
        '/store_item_assets/steam/apps/70/library_600x900.jpg',
      );
      expect(
        ProviderTransport.resolveArtworkRedirect(
          source,
          301,
          'https://shared.steamstatic.com/store_item_assets/steam/apps/70/library_600x900.jpg',
          hop: 0,
          maxRedirects: 3,
          allowRedirect: allowSteam,
        ),
        Uri.https(
          'shared.steamstatic.com',
          '/store_item_assets/steam/apps/70/library_600x900.jpg',
        ),
      );
      expect(
        ProviderTransport.resolveArtworkRedirect(
          source,
          302,
          '/relative/cover.jpg',
          hop: 2,
          maxRedirects: 3,
          allowRedirect: allowSteam,
        ),
        Uri.https('shared.cloudflare.steamstatic.com', '/relative/cover.jpg'),
      );
      expect(
        () => ProviderTransport.resolveArtworkRedirect(
          source,
          301,
          'https://evil.example/cover.jpg',
          hop: 0,
          maxRedirects: 3,
          allowRedirect: allowSteam,
        ),
        throwsStateError,
      );
      expect(
        () => ProviderTransport.resolveArtworkRedirect(
          source,
          301,
          'http://shared.steamstatic.com/cover.jpg',
          hop: 0,
          maxRedirects: 3,
          allowRedirect: allowSteam,
        ),
        throwsStateError,
      );
      expect(
        () => ProviderTransport.resolveArtworkRedirect(
          source,
          301,
          'https://shared.steamstatic.com/cover.jpg',
          hop: 3,
          maxRedirects: 3,
          allowRedirect: allowSteam,
        ),
        throwsStateError,
      );
      expect(
        ProviderTransport.resolveArtworkRedirect(
          source,
          301,
          'https://shared.steamstatic.com/cover.jpg',
          hop: 0,
          maxRedirects: 3,
          allowRedirect: null,
        ),
        isNull,
      );
    });
  });

  group('detectImageMime', () {
    test('accepts PNG, JPEG, and WebP magic bytes only', () {
      expect(detectImageMime(_png), 'image/png');
      expect(detectImageMime(_jpeg), 'image/jpeg');
      expect(detectImageMime(_webp), 'image/webp');
      expect(detectImageMime(_gif), isNull);
      expect(detectImageMime(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>')), isNull);
      expect(detectImageMime(utf8.encode('<!doctype html><html>')), isNull);
      expect(detectImageMime(utf8.encode('<?xml version="1.0"?>')), isNull);
      expect(detectImageMime([]), isNull);
      expect(detectImageMime([0x89, 0x50]), isNull);
    });
  });

  group('ArtworkCache', () {
    test('keys by standardOnly and canonical URI, never by entryId', () {
      final uri = Uri.parse('https://t.vndb.org/cv/12/345.jpg');
      final std1 = ArtworkCache.keyFor(uri, standardOnly: true);
      final std2 = ArtworkCache.keyFor(uri, standardOnly: true);
      final unr = ArtworkCache.keyFor(uri, standardOnly: false);
      expect(std1, std2);
      expect(std1, isNot(unr));
      expect(std1, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('fromEnvironment resolves ARTWORK_CACHE_DIR, BUILD_DIGEST_CACHE sibling, or memory', () {
      expect(ArtworkCache.fromEnvironment({}).directory, isNull);

      final dir = testFolder('art-env-');
      final explicit = path.join(dir.path, 'custom');
      expect(
        ArtworkCache.fromEnvironment({
          'ARTWORK_CACHE_DIR': explicit,
        }).directory!.path,
        explicit,
      );

      final digestFile = path.join(dir.path, 'cache', 'digests.json');
      expect(
        ArtworkCache.fromEnvironment({
          'BUILD_DIGEST_CACHE': digestFile,
        }).directory!.path,
        path.join(dir.path, 'cache', 'artwork'),
      );

      expect(
        () => ArtworkCache.fromEnvironment({'ARTWORK_CACHE_DIR': 'relative'}),
        throwsStateError,
      );
      expect(
        () => ArtworkCache.fromEnvironment({'BUILD_DIGEST_CACHE': 'relative'}),
        throwsStateError,
      );
    });

    test('in-memory LRU cache rejects non-images and evicts least-recently used', () async {
      final cache = ArtworkCache(maxBytes: _png.length + _jpeg.length);
      final k1 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/1.png'), standardOnly: true);
      final k2 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/2.jpg'), standardOnly: true);
      final k3 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/3.webp'), standardOnly: true);

      expect(await cache.put(k1, _gif), isNull);
      expect(await cache.put(k1, _png), isNotNull);
      expect(await cache.put(k2, _jpeg), isNotNull);
      // Touch k1 so k2 becomes least-recently used.
      expect(await cache.get(k1), isNotNull);
      expect(await cache.put(k3, _webp), isNotNull);
      // k2 should be evicted; k1 stays if budget fits, otherwise oldest evicted.
      expect(await cache.get(k2), isNull);
      expect(await cache.get(k3), isNotNull);
    });

    test('disk cache writes atomically, rejects corrupt bytes, and evicts oldest by mtime', () async {
      final dir = testFolder('art-disk-');
      final cache = ArtworkCache(directory: dir, maxBytes: 24);
      final k1 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/1.png'), standardOnly: true);
      final k2 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/2.jpg'), standardOnly: true);
      final k3 = ArtworkCache.keyFor(Uri.parse('https://t.vndb.org/3.png'), standardOnly: true);

      final stored1 = await cache.put(k1, _png);
      expect(stored1?.mime, 'image/png');
      final file1 = File(path.join(dir.path, k1));
      await file1.setLastModified(DateTime.utc(2024, 1, 1));

      expect(await cache.put(k2, _jpeg), isNotNull);
      final file2 = File(path.join(dir.path, k2));
      await file2.setLastModified(DateTime.utc(2024, 1, 2));

      // Adding k3 (12 bytes) makes total 34 > 24, so oldest (k1) is evicted.
      expect(await cache.put(k3, _png), isNotNull);
      expect(await cache.get(k1), isNull);
      expect((await cache.get(k2))?.mime, 'image/jpeg');
      expect((await cache.get(k3))?.mime, 'image/png');
      // No stray temp files remain.
      final names = dir.listSync().map((e) => path.basename(e.path)).toList();
      expect(names.where((n) => n.startsWith('.tmp-')), isEmpty);

      // Corrupt disk file is rejected and deleted.
      await file2.writeAsBytes(utf8.encode('<script>alert(1)</script>'));
      expect(await cache.get(k2), isNull);
      expect(await file2.exists(), isFalse);
      // Reject non-hex keys.
      expect(await cache.get('../escape'), isNull);
      expect(() => cache.put('../escape', _png), throwsFormatException);
    });
  });

  group('ArtworkRoute', () {
    test('enforces auth and scopes for entry and steam routes', () async {
      final cache = ArtworkCache();
      final unauthRoute = ArtworkRoute(
        authorize: (_, _) async => null,
        cache: cache,
      );
      expect(
        (await unauthRoute.handleCall(
          session,
          _request('https://host/api/v1/artwork/entry/1/cover'),
        )).statusCode,
        401,
      );
      expect(
        (await unauthRoute.handleCall(
          session,
          _request('https://host/api/v1/artwork/steam/400/capsule'),
        )).statusCode,
        401,
      );

      final route = ArtworkRoute(
        authorize: (_, _) async => reader,
        cache: cache,
        fetcher: (uri, {required limit}) async => _jpeg,
      );
      // Missing library.read -> 403.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
          Headers.empty(),
          caller: downloader,
        )).statusCode,
        403,
      );
      // Player without admin -> 403 on steam endpoints.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/steam/400/capsule'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        403,
      );
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/steam/400/header'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        403,
      );
      // Admin -> 200 on steam capsule and header.
      final capsule = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/steam/400/capsule'),
        Headers.empty(),
        caller: admin,
      );
      expect(capsule.statusCode, 200);
      expect(capsule.body.bodyType?.mimeType.toHeaderValue(), 'image/jpeg');
      expect(capsule.body.contentLength, _jpeg.length);
      final header = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/steam/400/header'),
        Headers.empty(),
        caller: admin,
      );
      expect(header.statusCode, 200);
    });

    test('rejects query strings, invalid paths, and traversal attempts', () async {
      final route = ArtworkRoute(
        authorize: (_, _) async => admin,
        cache: ArtworkCache(),
      );
      for (final bad in [
        '/api/v1/artwork/entry/1/cover?foo=bar',
        '/api/v1/artwork/steam/400/capsule?x=1',
      ]) {
        expect(
          (await route.serve(
            session,
            Uri.parse('https://host$bad'),
            Headers.empty(),
            caller: admin,
          )).statusCode,
          400,
          reason: bad,
        );
      }
      for (final bad in [
        '/api/v1/artwork/entry/0/cover',
        '/api/v1/artwork/entry/1/banner',
        '/api/v1/artwork/entry/../1/cover',
        '/api/v1/artwork/entry/1/cover%2fextra',
        '/api/v1/artwork/steam/0/header',
        '/api/v1/artwork/steam/400/grid',
        '/api/v1/artwork/unknown',
      ]) {
        expect(
          (await route.serve(
            session,
            Uri.parse('https://host$bad'),
            Headers.empty(),
            caller: admin,
          )).statusCode,
          404,
          reason: bad,
        );
      }
    });

    test('re-checks policy on every read for reviewed cover/hero and supports ETag/304/HEAD', () async {
      var standardOnly = true;
      final reviewed = <String, CoverFields>{
        'cover:1': {
          'bytes': base64Encode(_png),
          'sexual': 0,
          'violence': 0,
        },
        'cover:2': {
          'bytes': base64Encode(_jpeg),
          'sexual': 1,
          'violence': 0,
        },
        'hero:1': {
          'bytes': base64Encode(_webp),
          'sexual': 0,
          'violence': 0,
        },
      };
      final route = ArtworkRoute(
        authorize: (_, _) async => reader,
        cache: ArtworkCache(),
        standardOnly: () => standardOnly,
        readReviewed: (_, id, {slot = ArtworkSlot.cover, standardOnly}) async =>
            reviewed['${slot.cachePrefix}:$id'],
      );

      final res = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
        Headers.empty(),
        caller: reader,
      );
      expect(res.statusCode, 200);
      final expectedEtag = '"${sha256.convert(_png)}"';
      expect(res.headers['etag']?.single, expectedEtag);
      expect(res.headers['cache-control']?.single, 'private, max-age=3600');
      expect(res.headers['x-content-type-options']?.single, 'nosniff');
      expect(
        res.headers['content-security-policy']?.single,
        "sandbox; default-src 'none'; frame-ancestors 'none'",
      );
      final body = await res.read().fold<List<int>>([], (a, b) => a..addAll(b));
      expect(body, _png);

      // If-None-Match -> 304.
      final notModified = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
        Headers.fromMap({
          'if-none-match': [expectedEtag],
        }),
        caller: reader,
      );
      expect(notModified.statusCode, 304);
      expect(notModified.headers['etag']?.single, expectedEtag);

      // HEAD -> 200 with empty body and matching content-length.
      final head = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
        Headers.empty(),
        caller: reader,
        method: Method.head,
      );
      expect(head.statusCode, 200);
      expect(head.body.contentLength, _png.length);
      expect(head.body.bodyType?.mimeType.toHeaderValue(), 'image/png');
      final headBody = await head.read().fold<List<int>>([], (a, b) => a..addAll(b));
      expect(headBody, isEmpty);

      // Reviewed hero slot works; missing hero returns 404.
      final hero = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/1/hero'),
        Headers.empty(),
        caller: reader,
      );
      expect(hero.statusCode, 200);
      expect(hero.body.bodyType?.mimeType.toHeaderValue(), 'image/webp');
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/2/hero'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        404,
      );

      // Reviewed sexual cover blocked when standardOnly, served when unrestricted.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/2/cover'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        404,
      );
      standardOnly = false;
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/2/cover'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        200,
      );
    });

    test('VNDB cover fallback checks rating, host allowlist, caches by policy+URI, and sanitizes errors', () async {
      var standardOnly = true;
      final fetched = <Uri>[];
      var fetchResponse = () async => _jpeg;
      final metadata = <String, String>{
        'standard:v1': jsonEncode({
          'image': {
            'url': 'https://t.vndb.org/cv/1.jpg',
            'sexual': 0,
            'violence': 0,
            'votecount': 3,
          },
        }),
        'standard:v2': jsonEncode({
          'image': {
            'url': 'https://t.vndb.org/cv/2.jpg',
            'sexual': 0,
            'violence': 0,
            'votecount': 0,
          },
        }),
        'standard:v3': jsonEncode({
          'image': {
            'url': 'https://evil.example/cv/3.jpg',
            'sexual': 0,
            'violence': 0,
            'votecount': 5,
          },
        }),
        'standard:v4': jsonEncode({
          'image': {
            'url': 'https://t.vndb.org/cv/4.jpg',
            'sexual': 1,
            'violence': 0,
            'votecount': 5,
          },
        }),
      };
      final entries = {
        1: LibraryEntry(id: 1, folder: 'A', executable: 'a.exe', title: 'A', vndbId: 'v1'),
        2: LibraryEntry(id: 2, folder: 'B', executable: 'b.exe', title: 'B', vndbId: 'v2'),
        3: LibraryEntry(id: 3, folder: 'C', executable: 'c.exe', title: 'C', vndbId: 'v3'),
        4: LibraryEntry(id: 4, folder: 'D', executable: 'd.exe', title: 'D', vndbId: 'v4'),
        5: LibraryEntry(id: 5, folder: 'E', executable: 'e.exe', title: 'E', vndbId: 'v1'),
      };
      final cache = ArtworkCache();
      final route = ArtworkRoute(
        authorize: (_, _) async => reader,
        cache: cache,
        standardOnly: () => standardOnly,
        readReviewed: (_, _, {slot = ArtworkSlot.cover, standardOnly}) async => null,
        readEntry: (_, id) async => entries[id],
        readMetadata: (_, key) async => metadata[key],
        fetcher: (uri, {required limit}) async {
          expect(limit, ArtworkRoute.maxUpstreamBytes);
          fetched.add(uri);
          return fetchResponse();
        },
      );

      // First fetch populates cache; second entry sharing same VNDB URI hits cache!
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        200,
      );
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/5/cover'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        200,
      );
      expect(fetched, [Uri.parse('https://t.vndb.org/cv/1.jpg')]);

      // Unrated, disallowed host, and sexual images are blocked.
      for (final id in [2, 3, 4]) {
        expect(
          (await route.serve(
            session,
            Uri.parse('https://host/api/v1/artwork/entry/$id/cover'),
            Headers.empty(),
            caller: reader,
          )).statusCode,
          404,
          reason: 'entry $id should be blocked',
        );
      }
      expect(fetched, hasLength(1));

      // Switching policy misses the old policy's cache entry.
      standardOnly = false;
      metadata['unrestricted:v1'] = metadata['standard:v1']!;
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/entry/1/cover'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        200,
      );
      expect(fetched, hasLength(2));

      // Sanitized 502 on upstream failure / invalid magic bytes (no URL or error leak).
      metadata['unrestricted:v9'] = jsonEncode({
        'image': {'url': 'https://t.vndb.org/cv/secret-token-url.jpg'},
      });
      entries[9] = LibraryEntry(id: 9, folder: 'F', executable: 'f.exe', title: 'F', vndbId: 'v9');
      fetchResponse = () async => throw StateError('secret internal detail');
      final failRes = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/9/cover'),
        Headers.empty(),
        caller: reader,
      );
      expect(failRes.statusCode, 502);
      expect(await failRes.readAsString(), isEmpty);

      fetchResponse = () async => Uint8List.fromList(utf8.encode('<html>not image</html>'));
      final badMime = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/entry/9/cover'),
        Headers.empty(),
        caller: reader,
      );
      expect(badMime.statusCode, 502);
      expect(await badMime.readAsString(), isEmpty);
    });

    test('Steam capsule falls back to header.jpg when capsule returns 404', () async {
      final fetched = <Uri>[];
      final cache = ArtworkCache();
      final route = ArtworkRoute(
        authorize: (_, _) async => admin,
        cache: cache,
        fetcher: (uri, {required limit}) async {
          fetched.add(uri);
          if (uri.path.endsWith('/library_600x900.jpg')) {
            throw const UpstreamHttpException(404);
          }
          return _jpeg;
        },
      );
      final res = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/steam/12345/capsule'),
        Headers.empty(),
        caller: admin,
      );
      expect(res.statusCode, 200);
      expect(fetched, [
        Uri.https('shared.steamstatic.com', '/store_item_assets/steam/apps/12345/library_600x900.jpg'),
        Uri.https('shared.steamstatic.com', '/store_item_assets/steam/apps/12345/header.jpg'),
      ]);
      // Cached under the actual fetched canonical URI (header.jpg).
      final headerKey = ArtworkCache.keyFor(
        Uri.https('shared.steamstatic.com', '/store_item_assets/steam/apps/12345/header.jpg'),
        standardOnly: true,
      );
      expect(await cache.get(headerKey), isNotNull);
    });

    test('store artwork route validates auth, policy, hosts, cache, ETag, HEAD, and deterministic fallbacks', () async {
      var standardOnly = true;
      final fetched = <Uri>[];
      final products = <String, ({Map<String, dynamic> product, Set<String> extraArtworkHosts})>{
        'store-dlsite:default:RJ01014447': (
          product: {'id': 'RJ01014447', 'title': 'Safe DLsite', 'isAdult': false},
          extraArtworkHosts: const <String>{},
        ),
        'store-dlsite:default:BJ000501': (
          product: {'id': 'BJ000501', 'title': 'Safe Book', 'isAdult': false},
          extraArtworkHosts: const <String>{},
        ),
        'store-dlsite:default:VJ123456': (
          product: {'id': 'VJ123456', 'title': 'Adult Pro', 'isAdult': true},
          extraArtworkHosts: const <String>{},
        ),
        'store-jast:alt:42': (
          product: {
            'id': '42',
            'title': 'Safe JAST',
            'isAdult': false,
            'coverUrl': '//app.jaststore.com/media/image/cover.jpg',
          },
          extraArtworkHosts: const <String>{},
        ),
        'store-gog:default:100': (
          product: {
            'id': '100',
            'title': 'Unrated GOG',
            'isAdult': null,
            'coverUrl': 'https://images.gog-statics.com/hash_glx_vertical_cover.jpg',
          },
          extraArtworkHosts: const <String>{},
        ),
        'store-itch:default:7': (
          product: {
            'id': '7',
            'title': 'Bad Host Itch',
            'isAdult': false,
            'coverUrl': 'https://evil.example/cover.jpg',
          },
          extraArtworkHosts: const <String>{},
        ),
        'store-custom:default:9': (
          product: {
            'id': '9',
            'title': 'Custom Safe',
            'isAdult': false,
            'coverUrl': 'https://cdn.custom.example/box.png',
          },
          extraArtworkHosts: const {'cdn.custom.example'},
        ),
        'store-custom:default:10': (
          product: {
            'id': '10',
            'title': 'Custom Unrated',
            'isAdult': null,
            'coverUrl': 'https://cdn.custom.example/unrated.png',
          },
          extraArtworkHosts: const {'cdn.custom.example'},
        ),
        'store-steam:default:70': (
          product: {'id': '70', 'title': 'Half-Life', 'isAdult': false},
          extraArtworkHosts: const <String>{},
        ),
      };
      final cache = ArtworkCache();
      final route = ArtworkRoute(
        authorize: (_, _) async => admin,
        cache: cache,
        standardOnly: () => standardOnly,
        readStoreProduct: (storeId, accountId, productId) async =>
            products['$storeId:$accountId:$productId'],
        fetcher: (uri, {required limit}) async {
          expect(limit, ArtworkRoute.maxUpstreamBytes);
          fetched.add(uri);
          if (uri.path.endsWith('/RJ01014447_img_main.jpg') ||
              uri.path.endsWith('/RJ01014447_img_main.webp')) {
            throw const UpstreamHttpException(404);
          }
          return uri.path.endsWith('.png') ? _png : _jpeg;
        },
      );

      // Non-admin rejected with 403.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/RJ01014447'),
          Headers.empty(),
          caller: reader,
        )).statusCode,
        403,
      );

      // Query string -> 400; traversal / encoded slash / uncached -> 404.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/RJ01014447?x=1'),
          Headers.empty(),
          caller: admin,
        )).statusCode,
        400,
      );
      for (final bad in [
        '/api/v1/artwork/store/store-dlsite/default/../RJ01014447',
        '/api/v1/artwork/store/store-dlsite/default/a%2Fb',
        '/api/v1/artwork/store/store-dlsite/default/a%5Cb',
        '/api/v1/artwork/store/store-dlsite/default/missing',
        '/api/v1/artwork/store/bad-id/default/1',
        '/api/v1/artwork/store/store-dlsite/-bad/RJ01014447',
      ]) {
        expect(
          (await route.serve(
            session,
            Uri.parse('https://host$bad'),
            Headers.empty(),
            caller: admin,
          )).statusCode,
          404,
          reason: bad,
        );
      }

      // DLsite deterministic bucket fallback (modpub .jpg 404 -> .webp 404 -> resize 240x240).
      final dl = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/RJ01014447'),
        Headers.empty(),
        caller: admin,
      );
      expect(dl.statusCode, 200);
      expect(fetched, [
        Uri.https('img.dlsite.jp', '/modpub/images2/work/doujin/RJ01015000/RJ01014447_img_main.jpg'),
        Uri.https('img.dlsite.jp', '/modpub/images2/work/doujin/RJ01015000/RJ01014447_img_main.webp'),
        Uri.https('img.dlsite.jp', '/resize/images2/work/doujin/RJ01015000/RJ01014447_img_main_240x240.jpg'),
      ]);

      // DLsite coverUrl upgrades http:// and tries .webp + _240x240.jpg before productId fallback.
      final dlFallbackFetched = <Uri>[];
      final dlRoute = ArtworkRoute(
        authorize: (_, _) async => admin,
        cache: ArtworkCache(),
        readStoreProduct: (storeId, accountId, productId) async => (
          product: {
            'id': productId,
            'title': 'Localized Work',
            'isAdult': false,
            'coverUrl':
                'http://img.dlsite.jp/modpub/images2/work/doujin/RJ394000/RJ393654_img_main.jpg',
          },
          extraArtworkHosts: const <String>{},
        ),
        fetcher: (uri, {required limit}) async {
          dlFallbackFetched.add(uri);
          if (uri.path.endsWith('/RJ393654_img_main.jpg') ||
              uri.path.endsWith('/RJ393654_img_main.webp')) {
            throw const UpstreamHttpException(404);
          }
          return _jpeg;
        },
      );
      final dlLocalized = await dlRoute.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/RJ01040514'),
        Headers.empty(),
        caller: admin,
      );
      expect(dlLocalized.statusCode, 200);
      expect(dlFallbackFetched, [
        Uri.https('img.dlsite.jp', '/modpub/images2/work/doujin/RJ394000/RJ393654_img_main.jpg'),
        Uri.https('img.dlsite.jp', '/modpub/images2/work/doujin/RJ394000/RJ393654_img_main.webp'),
        Uri.https('img.dlsite.jp', '/resize/images2/work/doujin/RJ394000/RJ393654_img_main_240x240.jpg'),
      ]);

      // BJ bucket calculation.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/BJ000501'),
          Headers.empty(),
          caller: admin,
        )).statusCode,
        200,
      );
      expect(
        fetched.last,
        Uri.https('img.dlsite.jp', '/modpub/images2/work/books/BJ001000/BJ000501_img_main.jpg'),
      );

      // Protocol-relative JAST coverUrl normalized + ETag 304 + HEAD.
      final jast = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/store/store-jast/alt/42'),
        Headers.empty(),
        caller: admin,
      );
      expect(jast.statusCode, 200);
      final jastEtag = jast.headers['etag']!.single;
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-jast/alt/42'),
          Headers.fromMap({'if-none-match': [jastEtag]}),
          caller: admin,
        )).statusCode,
        304,
      );
      final jastHead = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/store/store-jast/alt/42'),
        Headers.empty(),
        caller: admin,
        method: Method.head,
      );
      expect(jastHead.statusCode, 200);
      expect(await jastHead.read().fold<List<int>>([], (a, b) => a..addAll(b)), isEmpty);

      // GOG allows unrated catalog cover when standardOnly=true.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-gog/default/100'),
          Headers.empty(),
          caller: admin,
        )).statusCode,
        200,
      );

      // Untrusted host and adult DLsite and unrated 3rd-party store blocked.
      for (final blocked in [
        '/api/v1/artwork/store/store-dlsite/default/VJ123456',
        '/api/v1/artwork/store/store-itch/default/7',
        '/api/v1/artwork/store/store-custom/default/10',
      ]) {
        expect(
          (await route.serve(
            session,
            Uri.parse('https://host$blocked'),
            Headers.empty(),
            caller: admin,
          )).statusCode,
          404,
          reason: blocked,
        );
      }

      // 3rd-party store with approved extraArtworkHosts succeeds.
      final custom = await route.serve(
        session,
        Uri.parse('https://host/api/v1/artwork/store/store-custom/default/9'),
        Headers.empty(),
        caller: admin,
      );
      expect(custom.statusCode, 200);
      expect(custom.body.bodyType?.mimeType.toHeaderValue(), 'image/png');

      // Steam store route fallback.
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-steam/default/70'),
          Headers.empty(),
          caller: admin,
        )).statusCode,
        200,
      );
      expect(
        fetched.last,
        Uri.https('shared.steamstatic.com', '/store_item_assets/steam/apps/70/library_600x900.jpg'),
      );

      // Unrestricted allows adult DLsite product.
      standardOnly = false;
      expect(
        (await route.serve(
          session,
          Uri.parse('https://host/api/v1/artwork/store/store-dlsite/default/VJ123456'),
          Headers.empty(),
          caller: admin,
        )).statusCode,
        200,
      );
    });
  });
}
