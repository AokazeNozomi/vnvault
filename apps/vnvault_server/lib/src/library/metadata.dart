import 'dart:convert';

import 'package:serverpod/serverpod.dart';

import '../generated/protocol.dart';
import '../extensions/extensions.dart';
import 'cover.dart';

final _vndbId = RegExp(r'^v[1-9][0-9]{0,9}$');

bool validVndbId(Object? value) => value is String && _vndbId.hasMatch(value);

String checkedVndbId(Object? value) {
  if (!validVndbId(value)) {
    throw const FormatException('Invalid VNDB identifier');
  }
  return value as String;
}

String _cacheKey(String id) =>
    '${Extensions.instance.standardOnly ? "standard" : "unrestricted"}:$id';

final _retry = <String, DateTime>{};
bool _loading = false;

Future<String> libraryDetails(Session session, int id) async {
  final entry = await LibraryEntry.db.findById(session, id);
  if (entry == null) throw StateError('Unknown library entry');
  final raw = await _providerDetails(session, entry);
  final cover = await readCover(session, id);
  return combineCover(raw, cover);
}

Future<String> _providerDetails(Session session, LibraryEntry entry) async {
  final id = entry.id!;
  final vndbId = entry.vndbId;
  if (vndbId == null) return '{}';
  final record = await MetadataRecord.db.findFirstRow(
    session,
    where: (row) => row.vndbId.equals(_cacheKey(vndbId)),
  );
  if (record != null) return record.payload;
  // Playnite imports supply a match without a payload. Only request IDs the
  // operator already matched. Never let a refresh change a concurrent rematch.
  final fallback = jsonEncode({'id': vndbId});
  final now = DateTime.now().toUtc();
  if (_loading || _retry[vndbId]?.isAfter(now) == true) return fallback;
  _loading = true;
  if (_retry.length >= 2048) _retry.remove(_retry.keys.first);
  _retry[vndbId] = now.add(const Duration(minutes: 5));
  try {
    final details = await _fetch(session, vndbId);
    _retry.remove(vndbId);
    final current = await LibraryEntry.db.findById(session, id);
    return current?.vndbId == vndbId ? jsonEncode(details) : '{}';
  } on Exception {
    return fallback;
  } on StateError {
    return fallback;
  } finally {
    _loading = false;
  }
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
  if (matches.length > 2000) {
    throw const FormatException('Import at most 2000 titles');
  }
  final byFolder = <String, String>{};
  for (final row in matches.cast<Map<String, dynamic>>()) {
    final folder = (row['folder'] as String).replaceAll('\\', '/');
    final id = checkedVndbId(row['vndbId']);
    if (folder
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        folder.contains(':') ||
        (byFolder[folder] ?? id) != id) {
      throw const FormatException('Ambiguous library folder');
    }
    byFolder[folder] = id;
  }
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
