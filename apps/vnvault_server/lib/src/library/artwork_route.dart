import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../builds/files.dart' show FileAuthorization;
import '../extensions/domain/manifest.dart';
import '../extensions/domain/store_policy.dart';
import '../extensions/domain/types.dart';
import '../extensions/extensions.dart';
import '../extensions/runtime/provider_transport.dart';
import '../generated/protocol.dart';
import 'artwork_cache.dart';
import 'cover.dart';
import 'entry_source_store.dart' as entry_source;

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

typedef StoreProductReader = Future<({
  Map<String, dynamic> product,
  Set<String> extraArtworkHosts,
})?> Function(
  String storeId,
  String accountId,
  String productId,
);

typedef EntrySourceReader = Future<entry_source.EntrySourceRecord?> Function(
  Session session,
  int id,
);

/// Authenticated server-side artwork proxy with per-read policy re-checks,
/// magic-byte validation, and cache keyed by policy + canonical upstream URI.
class ArtworkRoute extends Route {
  ArtworkRoute({
    required this.authorize,
    required this.cache,
    this._fetcher,
    bool Function()? standardOnly,
    ReviewedArtworkReader? readReviewed,
    LibraryEntryReader? readEntry,
    MetadataPayloadReader? readMetadata,
    this._readStoreProduct,
    EntrySourceReader? readEntrySource,
    Future<Set<String>> Function()? readExtraArtworkHosts,
  }) : _standardOnly = standardOnly ?? (() => Extensions.instance.standardOnly),
       _readReviewed = readReviewed ?? readArtwork,
       _readEntry =
           readEntry ??
           ((session, id) => LibraryEntry.db.findById(session, id)),
       _readMetadata = readMetadata ?? _defaultReadMetadata,
       _readEntrySource = readEntrySource ?? entry_source.readEntrySource,
       _readExtraArtworkHosts =
           readExtraArtworkHosts ?? Extensions.instance.effectiveAllowedHosts,
       super(path: '/**', methods: const {Method.get, Method.head});

  static final _defaultTransport = ProviderTransport();

  static const maxUpstreamBytes = 4 * 1024 * 1024;
  static const _cacheControl = 'private, max-age=3600';
  static const _csp = "sandbox; default-src 'none'; frame-ancestors 'none'";

  static const allowedHosts = {
    't.vndb.org',
    'cdn.steamgriddb.com',
    'cdn2.steamgriddb.com',
    'shared.steamstatic.com',
    'shared.cloudflare.steamstatic.com',
    'shared.akamai.steamstatic.com',
    'shared.fastly.steamstatic.com',
    'store.akamai.steamstatic.com',
    'cdn.cloudflare.steamstatic.com',
    'cdn.akamai.steamstatic.com',
    'cdn.fastly.steamstatic.com',
    'steamcdn-a.akamaihd.net',
    'img.dlsite.jp',
    'img.dlsite.com',
    'media.dlsite.com',
    'images.gog-statics.com',
    'images-1.gog-statics.com',
    'images-2.gog-statics.com',
    'images-3.gog-statics.com',
    'images-4.gog-statics.com',
    'img.itch.zone',
    'app.jaststore.com',
    'app.jastusa.com',
  };

  static final _entryPattern = RegExp(
    r'^/api/v1/artwork/entry/([1-9][0-9]{0,14})/(cover|hero)$',
  );
  static final _steamPattern = RegExp(
    r'^/api/v1/artwork/steam/([1-9][0-9]{0,14})/(capsule|header)$',
  );
  static const _dlsiteCoverHosts = {
    'img.dlsite.jp',
    'img.dlsite.com',
    'media.dlsite.com',
  };
  static final _dlsiteProductPattern = RegExp(r'^[RBV]J\d{6,8}$');
  static final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
  static final _encodedSlash = RegExp(r'%(?:2f|5c)', caseSensitive: false);

  final FileAuthorization authorize;
  final ArtworkCache cache;
  final ArtworkFetcher? _fetcher;
  final bool Function() _standardOnly;
  final ReviewedArtworkReader _readReviewed;
  final LibraryEntryReader _readEntry;
  final MetadataPayloadReader _readMetadata;
  final StoreProductReader? _readStoreProduct;
  final EntrySourceReader _readEntrySource;
  final Future<Set<String>> Function() _readExtraArtworkHosts;

  /// Policy gate shared by `/api/v1/artwork/store/...`, `/api/v1/artwork/entry/...`,
  /// and `library.details` `storeCover` metadata.
  static bool isStoreArtworkPermitted({
    required String storeId,
    required bool? isAdult,
    required bool standardOnly,
  }) {
    if (!standardOnly) return true;
    final allowsUnrated =
        BundledStorePolicy.all[storeId]?.allowsUnratedCatalog ?? false;
    return isAdult != true && (allowsUnrated || isAdult == false);
  }

  /// Resolves ordered, canonicalized HTTPS artwork candidate URLs for a store
  /// product, including DLsite format/bucket and Steam capsule/header fallbacks.
  static List<Uri> resolveStoreArtworkCandidates({
    required String storeId,
    required String productId,
    String? coverUrl,
    Set<String> extraHosts = const {},
  }) {
    final candidates = <Uri>[];
    final seen = <String>{};
    void addCandidate(Uri? raw) {
      if (raw == null) return;
      final canonical = _canonicalize(raw, extraHosts: extraHosts);
      if (canonical != null && seen.add(canonical.toString())) {
        candidates.add(canonical);
      }
    }

    Uri? primaryDlsiteCover;
    if (coverUrl != null && coverUrl.trim().isNotEmpty) {
      var trimmed = coverUrl.trim();
      if (trimmed.startsWith('//')) {
        trimmed = 'https:$trimmed';
      } else if (storeId == 'store-dlsite' &&
          trimmed.toLowerCase().startsWith('http://')) {
        final parsed = Uri.tryParse(trimmed);
        if (parsed != null &&
            parsed.userInfo.isEmpty &&
            _dlsiteCoverHosts.contains(parsed.host.toLowerCase())) {
          trimmed = 'https://${trimmed.substring(7)}';
        }
      }
      final parsedCover = Uri.tryParse(trimmed);
      final canonicalCover = parsedCover == null
          ? null
          : _canonicalize(parsedCover, extraHosts: extraHosts);
      if (canonicalCover != null && seen.add(canonicalCover.toString())) {
        candidates.add(canonicalCover);
        if (storeId == 'store-dlsite' &&
            _dlsiteCoverHosts.contains(canonicalCover.host)) {
          primaryDlsiteCover = canonicalCover;
        }
      }
    }
    if (primaryDlsiteCover != null) {
      final coverPath = primaryDlsiteCover.path;
      String? baseStem;
      if (coverPath.endsWith('_img_main.jpg')) {
        baseStem = coverPath.substring(0, coverPath.length - 4);
        addCandidate(primaryDlsiteCover.replace(path: '$baseStem.webp'));
      } else if (coverPath.endsWith('_img_main.webp')) {
        baseStem = coverPath.substring(0, coverPath.length - 5);
        addCandidate(primaryDlsiteCover.replace(path: '$baseStem.jpg'));
      }
      if (baseStem != null && baseStem.startsWith('/modpub/images2/work/')) {
        final resizeStem = baseStem.replaceFirst(
          '/modpub/images2/work/',
          '/resize/images2/work/',
        );
        addCandidate(
          primaryDlsiteCover.replace(path: '${resizeStem}_240x240.jpg'),
        );
      }
    }
    if (storeId == 'store-steam' && steamAppIdPattern.hasMatch(productId)) {
      addCandidate(_steamCapsuleUri(productId));
      addCandidate(_steamHeaderUri(productId));
    } else if (storeId == 'store-dlsite' &&
        _dlsiteProductPattern.hasMatch(productId)) {
      final prefix = productId.substring(0, 2);
      final digits = productId.substring(2);
      final numeric = int.tryParse(digits);
      if (numeric != null && numeric > 0) {
        final bucketNum = ((numeric + 999) ~/ 1000) * 1000;
        final bucket =
            '$prefix${bucketNum.toString().padLeft(digits.length, '0')}';
        final category = switch (prefix) {
          'VJ' => 'professional',
          'BJ' => 'books',
          _ => 'doujin',
        };
        addCandidate(
          Uri.https(
            'img.dlsite.jp',
            '/modpub/images2/work/$category/$bucket/${productId}_img_main.jpg',
          ),
        );
        addCandidate(
          Uri.https(
            'img.dlsite.jp',
            '/modpub/images2/work/$category/$bucket/${productId}_img_main.webp',
          ),
        );
        addCandidate(
          Uri.https(
            'img.dlsite.jp',
            '/resize/images2/work/$category/$bucket/${productId}_img_main_240x240.jpg',
          ),
        );
      }
    }
    return candidates;
  }

  /// Resolves policy-gated store cover metadata and candidates for an entry's
  /// recorded `vv_entry_source`, consulting the live catalog cache best-effort.
  static Future<
    ({bool? isAdult, List<Uri> candidates, Set<String> extraHosts})?
  >
  resolveEffectiveStoreCover({
    required entry_source.EntrySourceRecord source,
    required bool standardOnly,
    StoreProductReader? readStoreProduct,
    required Future<Set<String>> Function() readExtraArtworkHosts,
  }) async {
    ({Map<String, dynamic> product, Set<String> extraArtworkHosts})? cached;
    if (readStoreProduct != null) {
      try {
        cached = await readStoreProduct(
          source.store,
          source.account,
          source.productId,
        );
      } on Object {
        cached = null;
      }
    }
    final cachedIsAdult = cached?.product['isAdult'] is bool
        ? cached!.product['isAdult'] as bool
        : null;
    final bool? effectiveIsAdult = source.isAdult == true || cachedIsAdult == true
        ? true
        : (cachedIsAdult ?? source.isAdult);
    final rawCachedCover = cached?.product['coverUrl'];
    final effectiveCoverUrl =
        rawCachedCover is String && rawCachedCover.trim().isNotEmpty
        ? rawCachedCover.trim()
        : source.coverUrl;
    if (!isStoreArtworkPermitted(
      storeId: source.store,
      isAdult: effectiveIsAdult,
      standardOnly: standardOnly,
    )) {
      return null;
    }
    final extraHosts = cached?.extraArtworkHosts ?? await readExtraArtworkHosts();
    final candidates = resolveStoreArtworkCandidates(
      storeId: source.store,
      productId: source.productId,
      coverUrl: effectiveCoverUrl,
      extraHosts: extraHosts,
    );
    if (candidates.isEmpty) return null;
    return (
      isAdult: effectiveIsAdult,
      candidates: candidates,
      extraHosts: extraHosts,
    );
  }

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

  Future<List<int>> _fetch(
    Uri uri, {
    required int limit,
    required Set<String> extraHosts,
  }) {
    final override = _fetcher;
    if (override != null) {
      return override(uri, limit: limit);
    }
    return _defaultTransport.artwork(
      uri,
      limit: limit,
      allowRedirect: (target) =>
          _canonicalize(target, extraHosts: extraHosts) != null,
    );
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
    if (url.path.startsWith('/api/v1/artwork/store/')) {
      return _serveStore(url, input, caller: caller, isHead: isHead);
    }
    return Response(404);
  }

  Future<Response> _serveStore(
    Uri url,
    Headers input, {
    required AuthenticationInfo caller,
    required bool isHead,
  }) async {
    if (_encodedSlash.hasMatch(url.path) || url.path.contains('..')) {
      return Response(404);
    }
    final segments = url.pathSegments;
    if (segments.length != 7 ||
        segments[0] != 'api' ||
        segments[1] != 'v1' ||
        segments[2] != 'artwork' ||
        segments[3] != 'store') {
      return Response(404);
    }
    final storeId = segments[4];
    final accountId = segments[5];
    final productId = segments[6];
    if (!storeIdPattern.hasMatch(storeId) ||
        !isValidStoreAccountId(accountId) ||
        productId.isEmpty ||
        productId.length > 256 ||
        productId == '.' ||
        productId == '..' ||
        productId.contains('/') ||
        productId.contains(r'\') ||
        _controlChars.hasMatch(productId)) {
      return Response(404);
    }
    if (!caller.scopes.contains(const Scope('admin'))) {
      return Response(403);
    }
    final reader = _readStoreProduct;
    if (reader == null) return Response(404);
    final cached = await reader(storeId, accountId, productId);
    if (cached == null) return Response(404);
    final product = cached.product;
    final extraHosts = cached.extraArtworkHosts;
    final standardOnly = _standardOnly();
    final isAdult = product['isAdult'] is bool
        ? product['isAdult'] as bool
        : null;
    if (!isStoreArtworkPermitted(
      storeId: storeId,
      isAdult: isAdult,
      standardOnly: standardOnly,
    )) {
      return Response(404);
    }
    final rawCover = product['coverUrl'];
    final candidates = resolveStoreArtworkCandidates(
      storeId: storeId,
      productId: productId,
      coverUrl: rawCover is String ? rawCover : null,
      extraHosts: extraHosts,
    );
    if (candidates.isEmpty) return Response(404);
    return _fetchCached(
      candidates,
      standardOnly: standardOnly,
      input: input,
      isHead: isHead,
      extraHosts: extraHosts,
    );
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
    if (vndbId != null && vndbId.isNotEmpty) {
      final metaKey = '${standardOnly ? "standard" : "unrestricted"}:$vndbId';
      final rawPayload = await _readMetadata(session, metaKey);
      if (rawPayload != null) {
        final Object? decoded;
        try {
          decoded = jsonDecode(rawPayload);
        } on FormatException {
          return Response(404);
        }
        if (decoded is! Map<String, dynamic>) return Response(404);
        final image = decoded['image'];
        if (image != null) {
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
      }
    }

    final source = await _readEntrySource(session, entryId);
    if (source == null) return Response(404);
    final resolved = await resolveEffectiveStoreCover(
      source: source,
      standardOnly: standardOnly,
      readStoreProduct: _readStoreProduct,
      readExtraArtworkHosts: _readExtraArtworkHosts,
    );
    if (resolved == null) return Response(404);
    return _fetchCached(
      resolved.candidates,
      standardOnly: standardOnly,
      input: input,
      isHead: isHead,
      extraHosts: resolved.extraHosts,
    );
  }

  static Uri _steamCapsuleUri(String appId) => Uri.https(
    'shared.steamstatic.com',
    '/store_item_assets/steam/apps/$appId/library_600x900.jpg',
  );

  static Uri _steamHeaderUri(String appId) => Uri.https(
    'shared.steamstatic.com',
    '/store_item_assets/steam/apps/$appId/header.jpg',
  );

  Future<Response> _serveSteam(
    String appId,
    String kind,
    Headers input, {
    required bool isHead,
  }) async {
    final standardOnly = _standardOnly();
    final capsule = _steamCapsuleUri(appId);
    final header = _steamHeaderUri(appId);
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
    Set<String> extraHosts = const {},
  }) async {
    var failureStatus = 404;
    for (final rawCandidate in candidates) {
      final canonical = _canonicalize(rawCandidate, extraHosts: extraHosts);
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
        final bytes = await _fetch(
          canonical,
          limit: maxUpstreamBytes,
          extraHosts: extraHosts,
        );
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

  static Uri? _canonicalize(Uri uri, {Set<String> extraHosts = const {}}) {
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
      validateAllowedHttpsOrigin(
        canonical,
        extraHosts.isEmpty ? allowedHosts : {...allowedHosts, ...extraHosts},
      );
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
