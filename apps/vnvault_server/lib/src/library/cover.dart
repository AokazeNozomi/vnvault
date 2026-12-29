import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

import '../extensions/domain/manifest.dart';
import '../extensions/extensions.dart';
import '../extensions/runtime/provider_transport.dart';
import '../filesystem/random_token.dart';
import '../generated/protocol.dart';

typedef CoverFields = Map<String, dynamic>;
typedef CoverLookup = Future<Map<String, dynamic>> Function(String id);

enum ArtworkSlot {
  cover(
    pathPrefix: '/thumb/',
    maxBytes: 512 * 1024,
    cachePrefix: 'cover',
    responseKey: 'artwork',
    reviewedKey: 'reviewedCover',
  ),
  hero(
    pathPrefix: '/hero_thumb/',
    maxBytes: 1024 * 1024,
    cachePrefix: 'hero',
    responseKey: 'heroes',
    reviewedKey: 'reviewedHero',
  );

  const ArtworkSlot({
    required this.pathPrefix,
    required this.maxBytes,
    required this.cachePrefix,
    required this.responseKey,
    required this.reviewedKey,
  });

  final String pathPrefix;
  final int maxBytes;
  final String cachePrefix;
  final String responseKey;
  final String reviewedKey;
}

/// The extension supplies metadata. Only an explicitly reviewed rendition is
/// cached, so a later CDN change cannot substitute unreviewed pixels.
class CoverReview {
  CoverReview({
    required this.lookup,
    required this.transport,
    required this.standardOnly,
  });

  final CoverLookup lookup;
  final ProviderTransport transport;
  final bool standardOnly;
  static const maxBytes = 512 * 1024;
  static const _hosts = {'cdn.steamgriddb.com', 'cdn2.steamgriddb.com'};

  Future<CoverFields> preview(
    int entry,
    String game,
    int index, {
    ArtworkSlot slot = ArtworkSlot.cover,
    bool allowSkip = false,
  }) async {
    if (entry < 1 ||
        !RegExp(r'^[1-9][0-9]{0,14}$').hasMatch(game) ||
        index < 0 ||
        index >= 100) {
      throw const FormatException('Invalid artwork selection');
    }
    final result = await lookup(game);
    final items = result[slot.responseKey];
    if (result['id'] != game || items is! List || index >= items.length) {
      throw StateError('Artwork unavailable');
    }
    final selection = {
      'game': game,
      'index': index,
      'count': items.length.clamp(1, 100),
    };
    try {
      return {
        ...selection,
        ...await _rendition(
          entry,
          game,
          index,
          items[index] as CoverFields,
          slot: slot,
        ),
      };
    } on Object {
      if (!allowSkip) rethrow;
      return {...selection, 'available': false};
    }
  }

  Future<CoverFields> _rendition(
    int entry,
    String game,
    int index,
    CoverFields item, {
    required ArtworkSlot slot,
  }) async {
    if (item['sexual'] != 0) throw StateError('Unrated artwork');
    final source = Uri.parse(item['thumbnail'] as String);
    validateAllowedHttpsOrigin(source, _hosts);
    if (source.hasQuery ||
        source.path.length > 512 ||
        !source.path.startsWith(slot.pathPrefix)) {
      throw const FormatException('Unsupported rendition');
    }
    final bytes = await transport.artwork(source, limit: slot.maxBytes);
    if (bytes.isEmpty || bytes.length > slot.maxBytes) {
      throw StateError('Invalid artwork size');
    }
    final digest = sha256.convert([
      ...utf8.encode(
        jsonEncode([entry, game, index, slot.cachePrefix, source.toString()]),
      ),
      ...bytes,
    ]).toString();
    return {'digest': digest, 'bytes': base64Encode(bytes)};
  }

  CoverFields approve(CoverFields preview, CoverFields request) {
    final sexual = request['sexual'], violence = request['violence'];
    if (sexual is! int ||
        violence is! int ||
        sexual < 0 ||
        sexual > 2 ||
        violence < 0 ||
        violence > 2 ||
        standardOnly && sexual != 0) {
      throw const FormatException('Review both content ratings');
    }
    if (preview['digest'] is! String ||
        request['digest'] != preview['digest']) {
      throw StateError('Artwork changed. Review the new image.');
    }
    return {...preview, 'sexual': sexual, 'violence': violence};
  }
}

String coverCacheKey(
  int id, {
  required bool standardOnly,
  ArtworkSlot slot = ArtworkSlot.cover,
}) => '${slot.cachePrefix}:${standardOnly ? "standard" : "unrestricted"}:$id';

Future<CoverFields?> readArtwork(
  Session session,
  int id, {
  ArtworkSlot slot = ArtworkSlot.cover,
  Transaction? transaction,
  bool? standardOnly,
}) async {
  final effectiveStandardOnly = standardOnly ?? Extensions.instance.standardOnly;
  final cached = await MetadataRecord.db.findFirstRow(
    session,
    where: (row) => row.vndbId.equals(
      coverCacheKey(id, standardOnly: effectiveStandardOnly, slot: slot),
    ),
    transaction: transaction,
  );
  return cached == null ? null : jsonDecode(cached.payload) as CoverFields;
}

Future<CoverFields?> readCover(
  Session session,
  int id, {
  Transaction? transaction,
  bool? standardOnly,
}) => readArtwork(
  session,
  id,
  slot: ArtworkSlot.cover,
  transaction: transaction,
  standardOnly: standardOnly,
);

Future<CoverFields?> readHero(
  Session session,
  int id, {
  Transaction? transaction,
  bool? standardOnly,
}) => readArtwork(
  session,
  id,
  slot: ArtworkSlot.hero,
  transaction: transaction,
  standardOnly: standardOnly,
);

const storeCoverKey = 'storeCover';

/// Only this server-side review can supply these reserved fields. Extension
/// payloads cannot overwrite a manual cover/hero/storeCover or revive a removed one.
String combineCover(
  String payload,
  CoverFields? cover, {
  CoverFields? hero,
  CoverFields? storeCover,
}) {
  if (cover == null && hero == null && storeCover == null && payload == '{}') {
    return payload;
  }
  final details = jsonDecode(payload) as CoverFields;
  details.remove(ArtworkSlot.cover.reviewedKey);
  details.remove(ArtworkSlot.hero.reviewedKey);
  details.remove(storeCoverKey);
  if (cover != null) details[ArtworkSlot.cover.reviewedKey] = cover;
  if (hero != null) details[ArtworkSlot.hero.reviewedKey] = hero;
  if (storeCover != null) details[storeCoverKey] = storeCover;
  return jsonEncode(details);
}

/// Typed cover/hero review workflow used by `AdminService` without bouncing
/// structured commands back through untyped action maps.
final class CoverService {
  CoverService({
    Future<LibraryEntry?> Function(Session session, int id)? findEntry,
    Future<CoverFields?> Function(
      Session session,
      int id, {
      Transaction? transaction,
      bool? standardOnly,
    })?
    readExistingCover,
    Future<CoverFields?> Function(
      Session session,
      int id, {
      ArtworkSlot slot,
      Transaction? transaction,
      bool? standardOnly,
    })?
    readExistingArtwork,
    this._coverReview,
    this._standardOnlyOverride,
  }) : _findEntry =
           findEntry ?? ((session, entryId) => LibraryEntry.db.findById(session, entryId)),
       _readExistingArtwork =
           readExistingArtwork ??
           ((session, id, {slot = ArtworkSlot.cover, transaction, standardOnly}) =>
               slot == ArtworkSlot.cover && readExistingCover != null
               ? readExistingCover(
                   session,
                   id,
                   transaction: transaction,
                   standardOnly: standardOnly,
                 )
               : readArtwork(
                   session,
                   id,
                   slot: slot,
                   transaction: transaction,
                   standardOnly: standardOnly,
                 ));

  final Future<LibraryEntry?> Function(Session session, int id) _findEntry;
  final Future<CoverFields?> Function(
    Session session,
    int id, {
    ArtworkSlot slot,
    Transaction? transaction,
    bool? standardOnly,
  })
  _readExistingArtwork;
  final CoverReview? _coverReview;
  final bool? _standardOnlyOverride;

  bool _resolveStandardOnly() =>
      _standardOnlyOverride ??
      _coverReview?.standardOnly ??
      Extensions.instance.standardOnly;

  CoverReview _resolveReview(bool standardOnly) =>
      _coverReview ??
      CoverReview(
        lookup: (game) => Extensions.instance.invoke(
          'metadata-steamgriddb',
          'details',
          {'id': game},
        ),
        transport: ProviderTransport(),
        standardOnly: standardOnly,
      );

  Future<CoverFields> preview(
    Session session, {
    required int id,
    required String game,
    required int index,
    ArtworkSlot slot = ArtworkSlot.cover,
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    final standardOnly = _resolveStandardOnly();
    final preview = await _resolveReview(standardOnly).preview(
      id,
      game,
      index,
      slot: slot,
      allowSkip: true,
    );
    final existing = await _readExistingArtwork(
      session,
      id,
      slot: slot,
      standardOnly: standardOnly,
    );
    return {
      ...preview,
      'standardOnly': standardOnly,
      'version': existing?['version'],
    };
  }

  Future<CoverFields> save(
    Session session, {
    required int id,
    required String game,
    required int index,
    required String digest,
    required int sexual,
    required int violence,
    required String? version,
    ArtworkSlot slot = ArtworkSlot.cover,
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    final standardOnly = _resolveStandardOnly();
    final review = _resolveReview(standardOnly);
    final preview = await review.preview(
      id,
      game,
      index,
      slot: slot,
      allowSkip: false,
    );
    final selection = review.approve(preview, {
      'digest': digest,
      'sexual': sexual,
      'violence': violence,
    });
    return _persist(
      session,
      id: id,
      slot: slot,
      expectedVersion: version,
      standardOnly: standardOnly,
      selection: selection,
    );
  }

  Future<CoverFields> remove(
    Session session, {
    required int id,
    required String? version,
    ArtworkSlot slot = ArtworkSlot.cover,
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    return _persist(
      session,
      id: id,
      slot: slot,
      expectedVersion: version,
      standardOnly: _resolveStandardOnly(),
      selection: null,
    );
  }

  Future<CoverFields> _persist(
    Session session, {
    required int id,
    required ArtworkSlot slot,
    required String? expectedVersion,
    required bool standardOnly,
    required CoverFields? selection,
  }) => session.db.transaction((tx) async {
    final row = await LibraryEntry.db.findFirstRow(
      session,
      where: (entry) => entry.id.equals(id),
      transaction: tx,
      lockMode: LockMode.forUpdate,
    );
    if (row == null) throw StateError('Title unavailable');
    final key = coverCacheKey(id, standardOnly: standardOnly, slot: slot);
    final old = await _readExistingArtwork(
      session,
      id,
      slot: slot,
      transaction: tx,
      standardOnly: standardOnly,
    );
    if (expectedVersion != old?['version']) {
      throw StateError('Another administrator updated the ${slot.cachePrefix}');
    }
    if (selection == null) {
      await MetadataRecord.db.deleteWhere(
        session,
        where: (item) => item.vndbId.equals(key),
        transaction: tx,
      );
    } else {
      final now = DateTime.now().toUtc();
      final nextVersion = randomHexToken(16);
      await MetadataRecord.db.upsert(
        session,
        [
          MetadataRecord(
            vndbId: key,
            payload: jsonEncode({...selection, 'version': nextVersion}),
            refreshed: now,
          ),
        ],
        conflictColumns: (item) => [item.vndbId],
        transaction: tx,
      );
    }
    return <String, dynamic>{'saved': selection != null};
  });
}
