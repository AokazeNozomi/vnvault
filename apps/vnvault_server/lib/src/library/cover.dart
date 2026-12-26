import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

import '../extensions/extensions.dart';
import '../extensions/manifest.dart';
import '../extensions/transport.dart';
import '../generated/protocol.dart';
import '../random_token.dart';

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

String _coverKey(int id) =>
    'cover:${Extensions.instance.standardOnly ? "standard" : "unrestricted"}:$id';

Future<CoverFields?> readCover(
  Session session,
  int id, {
  Transaction? transaction,
}) async {
  final cached = await MetadataRecord.db.findFirstRow(
    session,
    where: (row) => row.vndbId.equals(_coverKey(id)),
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

Future<CoverFields> reviewCover(
  Session session,
  String action,
  CoverFields request, {
  Future<LibraryEntry?> Function(Session session, int id)? findEntry,
  Future<CoverFields?> Function(Session session, int id)? readOldCover,
  CoverReview? coverReview,
  bool? standardOnlyOverride,
}) async {
  final id = request['id'] as int;
  final lookupEntry =
      findEntry ?? ((s, entryId) => LibraryEntry.db.findById(s, entryId));
  final readExisting = readOldCover ?? ((s, entryId) => readCover(s, entryId));
  if (await lookupEntry(session, id) == null) {
    throw StateError('Title unavailable');
  }
  final registry = coverReview == null ? Extensions.instance : null;
  final standardOnly = standardOnlyOverride ?? registry!.standardOnly;
  final review =
      coverReview ??
      CoverReview(
        lookup: (game) =>
            registry!.invoke('metadata-steamgriddb', 'details', {'id': game}),
        transport: ProviderTransport(),
        standardOnly: standardOnly,
      );
  CoverFields? selection;
  if (action != 'removeCover') {
    final preview = await review.preview(
      id,
      request['game'] as String,
      request['index'] as int,
      allowSkip: action == 'previewCover',
    );
    if (action == 'previewCover') {
      final old = await readExisting(session, id);
      return {
        ...preview,
        'standardOnly': standardOnly,
        'version': old?['version'],
      };
    }
    if (action != 'saveCover') throw ArgumentError('Invalid cover action');
    selection = review.approve(preview, request);
  }
  return session.db.transaction((tx) async {
    final row = await LibraryEntry.db.findFirstRow(
      session,
      where: (entry) => entry.id.equals(id),
      transaction: tx,
      lockMode: LockMode.forUpdate,
    );
    if (row == null) throw StateError('Title unavailable');
    final old = await readCover(session, id, transaction: tx);
    if (request['version'] != old?['version']) {
      throw StateError('Another administrator updated the cover');
    }
    if (selection == null) {
      await MetadataRecord.db.deleteWhere(
        session,
        where: (item) => item.vndbId.equals(_coverKey(id)),
        transaction: tx,
      );
    } else {
      final now = DateTime.now().toUtc();
      final version = randomHexToken(16);
      await MetadataRecord.db.upsert(
        session,
        [
          MetadataRecord(
            vndbId: _coverKey(id),
            payload: jsonEncode({...selection, 'version': version}),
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
