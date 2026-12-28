import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

import '../builds/files.dart' show FileAuthorization;
import '../extensions/domain/manifest.dart';
import '../extensions/extensions.dart';
import '../extensions/runtime/provider_transport.dart';
import '../generated/protocol.dart';
import 'artwork_cache.dart';
import 'cover.dart';

typedef ArtworkFetcher = Future<List<int>> Function(
  Uri uri, {
  required int limit,
});

typedef ReviewedArtworkReader = Future<CoverFields?> Function(
  Session session,
  int id, {
  ArtworkSlot slot,
  bool? standardOnly,
});

typedef LibraryEntryReader = Future<LibraryEntry?> Function(
  Session session,
  int id,
);

typedef MetadataPayloadReader = Future<String?> Function(
  Session session,
  String cacheKey,
);

/// Authenticated server-side artwork proxy with per-read policy re-checks,
/// magic-byte validation, and cache keyed by policy + canonical upstream URI.
class ArtworkRoute extends Route {
  ArtworkRoute({
    required this.authorize,
    required this.cache,
    ArtworkFetcher? fetcher,
    bool Function()? standardOnly,
    ReviewedArtworkReader? readReviewed,
    LibraryEntryReader? readEntry,
    MetadataPayloadReader? readMetadata,
  }) : _fetcher = fetcher ?? _defaultTransport.artwork,
       _standardOnly = standardOnly ?? (() => Extensions.instance.standardOnly),
       _readReviewed = readReviewed ?? readArtwork,
       _readEntry =
           readEntry ??
           ((session, id) => LibraryEntry.db.findById(session, id)),
       _readMetadata = readMetadata ?? _defaultReadMetadata,
       super(path: '/**', methods: const {Method.get, Method.head});

  static final _defaultTransport = ProviderTransport();

  static const maxUpstreamBytes = 1024 * 1024;
  static const _cacheControl = 'private, max-age=3600';
  static const _csp = "sandbox; default-src 'none'; frame-ancestors 'none'";

  static const allowedHosts = {
    't.vndb.org',
    'cdn.steamgriddb.com',
    'cdn2.steamgriddb.com',
    'shared.cloudflare.steamstatic.com',
    'shared.akamai.steamstatic.com',
    'shared.fastly.steamstatic.com',
    'cdn.cloudflare.steamstatic.com',
    'cdn.akamai.steamstatic.com',
    'steamcdn-a.akamaihd.net',
  };

  static final _entryPattern = RegExp(
    r'^/api/v1/artwork/entry/([1-9][0-9]{0,14})/(cover|hero)$',
  );
  static final _steamPattern = RegExp(
    r'^/api/v1/artwork/steam/([1-9][0-9]{0,14})/(capsule|header)$',
  );

  final FileAuthorization authorize;
  final ArtworkCache cache;
  final ArtworkFetcher _fetcher;
  final bool Function() _standardOnly;
  final ReviewedArtworkReader _readReviewed;
  final LibraryEntryReader _readEntry;
  final MetadataPayloadReader _readMetadata;

  static Future<String?> _defaultReadMetadata(
    Session session,
    String cacheKey,
  ) async {
    final row = await MetadataRecord.db.findFirstRow(
      session,
      where: (item) => item.vndbId.equals(cacheKey),
    );
    return row?.payload;
  }

  @override
  Future<Response> handleCall(Session session, Request request) async {
    final caller = await authorize(session, request);
    if (caller == null) return Response(401);
    return serve(
      session,
      request.url,
      request.headers,
      caller: caller,
      method: request.method,
    );
  }

  Future<Response> serve(
    Session session,
    Uri url,
    Headers input, {
    required AuthenticationInfo caller,
    Method method = Method.get,
  }) async {
    if (url.hasQuery || url.hasFragment) return Response(400);
    final isHead = method == Method.head;
    final entryMatch = _entryPattern.firstMatch(url.path);
    if (entryMatch != null) {
      if (!caller.scopes.contains(const Scope('library.read'))) {
        return Response(403);
      }
      final entryId = int.parse(entryMatch[1]!);
      final slot = entryMatch[2] == 'hero'
          ? ArtworkSlot.hero
          : ArtworkSlot.cover;
      return _serveEntry(session, entryId, slot, input, isHead: isHead);
    }
    final steamMatch = _steamPattern.firstMatch(url.path);
    if (steamMatch != null) {
      if (!caller.scopes.contains(const Scope('admin'))) {
        return Response(403);
      }
      final appId = steamMatch[1]!;
      final kind = steamMatch[2]!;
      return _serveSteam(appId, kind, input, isHead: isHead);
    }
    return Response(404);
  }

  Future<Response> _serveEntry(
    Session session,
    int entryId,
    ArtworkSlot slot,
    Headers input, {
    required bool isHead,
  }) async {
    final standardOnly = _standardOnly();
    final reviewed = await _readReviewed(
      session,
      entryId,
      slot: slot,
      standardOnly: standardOnly,
    );
    if (reviewed != null) {
      if (standardOnly && reviewed['sexual'] != 0) {
        return Response(404);
      }
      final encoded = reviewed['bytes'];
      if (encoded is! String || encoded.isEmpty) return Response(404);
      final Uint8List bytes;
      try {
        bytes = base64Decode(encoded);
      } on FormatException {
        return Response(404);
      }
      if (bytes.isEmpty || bytes.length > slot.maxBytes) return Response(404);
      final mime = detectImageMime(bytes);
      if (mime == null) return Response(404);
      final digest = sha256.convert(bytes).toString();
      return _buildResponse(bytes, mime, digest, input, isHead: isHead);
    }
    if (slot == ArtworkSlot.hero) return Response(404);

    final entry = await _readEntry(session, entryId);
    final vndbId = entry?.vndbId;
    if (vndbId == null || vndbId.isEmpty) return Response(404);
    final metaKey = '${standardOnly ? "standard" : "unrestricted"}:$vndbId';
    final rawPayload = await _readMetadata(session, metaKey);
    if (rawPayload == null) return Response(404);
    final Object? decoded;
    try {
      decoded = jsonDecode(rawPayload);
    } on FormatException {
      return Response(404);
    }
    if (decoded is! Map<String, dynamic>) return Response(404);
    final image = decoded['image'];
    if (image is! Map<String, dynamic>) return Response(404);
    if (standardOnly) {
      final votecount = image['votecount'];
      if (votecount is! num ||
          votecount <= 0 ||
          image['sexual'] != 0 ||
          image['violence'] != 0) {
        return Response(404);
      }
    }
    final rawUrl = image['url'] ?? image['thumbnail'];
    if (rawUrl is! String || rawUrl.isEmpty) return Response(404);
    final parsed = Uri.tryParse(rawUrl);
    if (parsed == null) return Response(404);
    final canonical = _canonicalize(parsed);
    if (canonical == null) return Response(404);
    return _fetchCached(
      [canonical],
      standardOnly: standardOnly,
      input: input,
      isHead: isHead,
    );
  }

  Future<Response> _serveSteam(
    String appId,
    String kind,
    Headers input, {
    required bool isHead,
  }) async {
    final standardOnly = _standardOnly();
    final capsule = Uri.https(
      'shared.cloudflare.steamstatic.com',
      '/store_item_assets/steam/apps/$appId/library_600x900.jpg',
    );
    final header = Uri.https(
      'shared.cloudflare.steamstatic.com',
      '/store_item_assets/steam/apps/$appId/header.jpg',
    );
    final candidates = kind == 'capsule' ? [capsule, header] : [header];
    return _fetchCached(
      candidates,
      standardOnly: standardOnly,
      input: input,
      isHead: isHead,
    );
  }

  Future<Response> _fetchCached(
    List<Uri> candidates, {
    required bool standardOnly,
    required Headers input,
    required bool isHead,
  }) async {
    var failureStatus = 404;
    for (final rawCandidate in candidates) {
      final canonical = _canonicalize(rawCandidate);
      if (canonical == null) {
        failureStatus = 404;
        continue;
      }
      final key = ArtworkCache.keyFor(canonical, standardOnly: standardOnly);
      final cached = await cache.get(key);
      if (cached != null) {
        return _buildResponse(
          cached.bytes,
          cached.mime,
          cached.sha256,
          input,
          isHead: isHead,
        );
      }
      try {
        final bytes = await _fetcher(canonical, limit: maxUpstreamBytes);
        if (bytes.isEmpty ||
            bytes.length > maxUpstreamBytes ||
            detectImageMime(bytes) == null) {
          failureStatus = 502;
          continue;
        }
        final stored = await cache.put(key, bytes);
        if (stored == null) {
          failureStatus = 502;
          continue;
        }
        return _buildResponse(
          stored.bytes,
          stored.mime,
          stored.sha256,
          input,
          isHead: isHead,
        );
      } on UpstreamHttpException catch (e) {
        failureStatus = e.statusCode == 404 ? 404 : 502;
      } on Object {
        failureStatus = 502;
      }
    }
    return Response(failureStatus);
  }

  static Uri? _canonicalize(Uri uri) {
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final canonical = Uri(
      scheme: 'https',
      host: uri.host.toLowerCase(),
      port: 443,
      path: uri.path,
      query: uri.hasQuery ? uri.query : null,
    );
    try {
      validateAllowedHttpsOrigin(canonical, allowedHosts);
    } on FormatException {
      return null;
    }
    return canonical;
  }

  static Response _buildResponse(
    Uint8List bytes,
    String mime,
    String digest,
    Headers input, {
    required bool isHead,
  }) {
    final etag = '"$digest"';
    final baseHeaders = <String, List<String>>{
      'etag': [etag],
      'cache-control': [_cacheControl],
      'x-content-type-options': ['nosniff'],
      'content-security-policy': [_csp],
    };
    if (_matchesIfNoneMatch(input['if-none-match'], etag)) {
      return Response(304, headers: Headers.fromMap(baseHeaders));
    }
    final body = Body.fromDataStream(
      isHead ? const Stream<Uint8List>.empty() : Stream.value(bytes),
      contentLength: bytes.length,
      mimeType: MimeType.parse(mime),
    );
    return Response.ok(
      headers: Headers.fromMap(baseHeaders),
      body: body,
    );
  }

  static bool _matchesIfNoneMatch(Iterable<String>? values, String etag) {
    if (values == null) return false;
    for (final header in values) {
      for (final raw in header.split(',')) {
        final candidate = raw.trim();
        if (candidate == '*' || candidate == etag || candidate == 'W/$etag') {
          return true;
        }
      }
    }
    return false;
  }
}
