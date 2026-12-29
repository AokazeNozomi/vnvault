import 'dart:convert';

import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart' as validation;

import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import 'artwork_route.dart';
import 'cover.dart';
import 'entry_source_store.dart';

bool isValidVndbId(Object? value) =>
    value is String && validation.validVndbId.hasMatch(value);

String checkedVndbId(Object? value) {
  if (!isValidVndbId(value)) {
    throw const FormatException('Invalid VNDB identifier');
  }
  return value as String;
}

String _cacheKey(String id) =>
    '${Extensions.instance.standardOnly ? "standard" : "unrestricted"}:$id';

final _retry = <String, DateTime>{};
final _inFlight = <String>{};

Future<String> libraryDetails(Session session, int id) async {
  final entry = await LibraryEntry.db.findById(session, id);
  if (entry == null) throw StateError('Unknown library entry');
  final raw = await loadProviderDetails(
    entryId: id,
    vndbId: entry.vndbId,
    readCache: (key) async => (await MetadataRecord.db.findFirstRow(
      session,
      where: (row) => row.vndbId.equals(_cacheKey(key)),
    ))?.payload,
    fetchDetails: (key) => _fetch(session, key),
    readCurrentVndbId: (entryId) async =>
        (await LibraryEntry.db.findById(session, entryId))?.vndbId,
    inFlight: _inFlight,
    retryAfter: _retry,
  );
  final cover = await readCover(session, id);
  final hero = await readHero(session, id);
  final storeCover = await resolveEntryStoreCover(
    entryId: id,
    standardOnly: Extensions.instance.standardOnly,
    readSource: (entryId) => readEntrySource(session, entryId),
    readStoreProduct: Extensions.instance.readCachedStoreProduct,
    readExtraArtworkHosts: Extensions.instance.effectiveAllowedHosts,
  );
  return combineCover(raw, cover, hero: hero, storeCover: storeCover);
}

/// Resolves the policy-gated reserved `storeCover` metadata for an entry.
/// Never includes raw upstream `coverUrl` values; clients load via `/cover`.
Future<CoverFields?> resolveEntryStoreCover({
  required int entryId,
  required bool standardOnly,
  required Future<EntrySourceRecord?> Function(int entryId) readSource,
  StoreProductReader? readStoreProduct,
  required Future<Set<String>> Function() readExtraArtworkHosts,
}) async {
  final source = await readSource(entryId);
  if (source == null) return null;
  final resolved = await ArtworkRoute.resolveEffectiveStoreCover(
    source: source,
    standardOnly: standardOnly,
    readStoreProduct: readStoreProduct,
    readExtraArtworkHosts: readExtraArtworkHosts,
  );
  if (resolved == null) return null;
  return {
    'store': source.store,
    'account': source.account,
    'productId': source.productId,
    'available': true,
    if (resolved.isAdult != null) 'isAdult': resolved.isAdult,
  };
}

/// Loads cached or live VNDB details for [vndbId], serializing only identical
/// IDs so concurrent lookups for distinct titles proceed in parallel and lock
/// contention never records a backoff entry in [retryAfter].
Future<String> loadProviderDetails({
  required int entryId,
  required String? vndbId,
  required Future<String?> Function(String vndbId) readCache,
  required Future<Map<String, dynamic>> Function(String vndbId) fetchDetails,
  required Future<String?> Function(int entryId) readCurrentVndbId,
  required Set<String> inFlight,
  required Map<String, DateTime> retryAfter,
  DateTime Function()? clock,
}) async {
  if (vndbId == null) return '{}';
  final cached = await readCache(vndbId);
  if (cached != null) return cached;
  // Playnite imports supply a match without a payload. Only request IDs the
  // operator already matched. Never let a refresh change a concurrent rematch.
  final fallback = jsonEncode({'id': vndbId});
  final now = (clock ?? DateTime.now)().toUtc();
  if (retryAfter[vndbId]?.isAfter(now) == true) return fallback;
  if (!inFlight.add(vndbId)) return fallback;
  try {
    final details = await fetchDetails(vndbId);
    retryAfter.remove(vndbId);
    final current = await readCurrentVndbId(entryId);
    return current == vndbId ? jsonEncode(details) : '{}';
  } on Exception {
    _recordRetry(retryAfter, vndbId, now);
    return fallback;
  } on StateError {
    _recordRetry(retryAfter, vndbId, now);
    return fallback;
  } finally {
    inFlight.remove(vndbId);
  }
}

void _recordRetry(
  Map<String, DateTime> retryAfter,
  String vndbId,
  DateTime now,
) {
  if (retryAfter.length >= 2048) retryAfter.remove(retryAfter.keys.first);
  retryAfter[vndbId] = now.add(const Duration(minutes: 5));
}

Future<Map<String, dynamic>> matchTitle(
  Session session,
  int id,
  String vndbId,
) async {
  final entry = await LibraryEntry.db.findById(session, id);
  if (entry == null) throw StateError('Unknown library entry');
  return _fetch(session, vndbId, match: entry);
}

Future<Map<String, dynamic>> _fetch(
  Session session,
  String vndbId, {
  LibraryEntry? match,
}) async {
  final details = await Extensions.instance.invoke('metadata-vndb', 'details', {
    'id': checkedVndbId(vndbId),
  });
  if (details['id'] != vndbId) {
    throw StateError('Provider returned a different title');
  }
  final payload = jsonEncode(details);
  if (utf8.encode(payload).length > 8 * 1024 * 1024) {
    throw StateError('Provider response too large');
  }
  await session.db.transaction((tx) async {
    await MetadataRecord.db.upsert(
      session,
      [
        MetadataRecord(
          vndbId: _cacheKey(vndbId),
          payload: payload,
          refreshed: DateTime.now().toUtc(),
        ),
      ],
      conflictColumns: (row) => [row.vndbId],
      transaction: tx,
    );
    if (match == null) return;
    match.vndbId = vndbId;
    await LibraryEntry.db.updateRow(
      session,
      match,
      columns: (row) => [row.vndbId],
      transaction: tx,
    );
  });
  return details;
}

/// Import a read-only Playnite export by exact relative folder. Never use
/// a path in an uploaded row for filesystem access or overwrite manual matches.
Future<int> importMatches(Session session, List<dynamic> matches) async {
  final parsed = validation.parsePlayniteMatches(matches, allowEmpty: true);
  final byFolder = {for (final row in parsed) row['folder']!: row['vndbId']!};
  if (byFolder.isEmpty) return 0;
  return session.db.transaction((tx) async {
    final current = await LibraryEntry.db.find(
      session,
      where: (row) =>
          row.folder.inSet(byFolder.keys.toSet()) & row.vndbId.equals(null),
      transaction: tx,
      lockMode: LockMode.forUpdate,
    );
    for (final entry in current) {
      entry.vndbId = byFolder[entry.folder];
    }
    if (current.isNotEmpty) {
      await LibraryEntry.db.update(
        session,
        current,
        columns: (row) => [row.vndbId],
        transaction: tx,
      );
    }
    return current.length;
  });
}
