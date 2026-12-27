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
    bool allowSkip = false,
  }) async {
    if (entry < 1 ||
        !RegExp(r'^[1-9][0-9]{0,14}$').hasMatch(game) ||
        index < 0 ||
        index >= 100) {
      throw const FormatException('Invalid artwork selection');
    }
    final result = await lookup(game);
    final items = result['artwork'];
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
        ...await _rendition(entry, game, index, items[index] as CoverFields),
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
    CoverFields item,
  ) async {
    if (item['sexual'] != 0) throw StateError('Unrated artwork');
    final source = Uri.parse(item['thumbnail'] as String);
    validateAllowedHttpsOrigin(source, _hosts);
    if (source.hasQuery ||
        source.path.length > 512 ||
        !source.path.startsWith('/thumb/')) {
      throw const FormatException('Unsupported rendition');
    }
    final bytes = await transport.artwork(source, limit: maxBytes);
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw StateError('Invalid artwork size');
    }
    final digest = sha256.convert([
      ...utf8.encode(jsonEncode([entry, game, index, source.toString()])),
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

String coverCacheKey(int id, {required bool standardOnly}) =>
    'cover:${standardOnly ? "standard" : "unrestricted"}:$id';

Future<CoverFields?> readCover(
  Session session,
  int id, {
  Transaction? transaction,
  bool? standardOnly,
}) async {
  final effectiveStandardOnly = standardOnly ?? Extensions.instance.standardOnly;
  final cached = await MetadataRecord.db.findFirstRow(
    session,
    where: (row) =>
        row.vndbId.equals(coverCacheKey(id, standardOnly: effectiveStandardOnly)),
    transaction: transaction,
  );
  return cached == null ? null : jsonDecode(cached.payload) as CoverFields;
}

/// Only this server-side review can supply this reserved field. Extension
/// payloads cannot overwrite a manual cover or revive a removed one.
String combineCover(String payload, CoverFields? cover) {
  if (cover == null && payload == '{}') return payload;
  final details = jsonDecode(payload) as CoverFields;
  details.remove('reviewedCover');
  if (cover != null) details['reviewedCover'] = cover;
  return jsonEncode(details);
}

/// Typed cover review workflow used by `AdminService` without bouncing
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
    this._coverReview,
    this._standardOnlyOverride,
  }) : _findEntry =
           findEntry ?? ((session, entryId) => LibraryEntry.db.findById(session, entryId)),
       _readExistingCover = readExistingCover ?? readCover;

  final Future<LibraryEntry?> Function(Session session, int id) _findEntry;
  final Future<CoverFields?> Function(
    Session session,
    int id, {
    Transaction? transaction,
    bool? standardOnly,
  })
  _readExistingCover;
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
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    final standardOnly = _resolveStandardOnly();
    final preview = await _resolveReview(standardOnly).preview(
      id,
      game,
      index,
      allowSkip: true,
    );
    final existing = await _readExistingCover(
      session,
      id,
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
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    final standardOnly = _resolveStandardOnly();
    final review = _resolveReview(standardOnly);
    final preview = await review.preview(id, game, index, allowSkip: false);
    final selection = review.approve(preview, {
      'digest': digest,
      'sexual': sexual,
      'violence': violence,
    });
    return _persist(
      session,
      id: id,
      expectedVersion: version,
      standardOnly: standardOnly,
      selection: selection,
    );
  }

  Future<CoverFields> remove(
    Session session, {
    required int id,
    required String? version,
  }) async {
    if (await _findEntry(session, id) == null) {
      throw StateError('Title unavailable');
    }
    return _persist(
      session,
      id: id,
      expectedVersion: version,
      standardOnly: _resolveStandardOnly(),
      selection: null,
    );
  }

  Future<CoverFields> _persist(
    Session session, {
    required int id,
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
    final key = coverCacheKey(id, standardOnly: standardOnly);
    final old = await _readExistingCover(
      session,
      id,
      transaction: tx,
      standardOnly: standardOnly,
    );
    if (expectedVersion != old?['version']) {
      throw StateError('Another administrator updated the cover');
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
