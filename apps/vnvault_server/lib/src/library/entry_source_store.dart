import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../extensions/domain/types.dart';
import '../filesystem/build_paths.dart';

const _maxProductIdLength = 256;
const _maxCoverUrlLength = 2048;

void _validateEntryId(int entryId) {
  if (entryId <= 0) {
    throw const FormatException('Invalid entry ID');
  }
}

void _validateProductId(String productId) {
  if (productId.isEmpty ||
      productId.trim().isEmpty ||
      productId.length > _maxProductIdLength ||
      productId == '.' ||
      productId == '..' ||
      productId.contains('/') ||
      productId.contains(r'\') ||
      controlCharactersPattern.hasMatch(productId)) {
    throw const FormatException('Invalid product ID');
  }
}

String? _validateCoverUrl(String? coverUrl) {
  if (coverUrl == null) return null;
  final trimmed = coverUrl.trim();
  if (trimmed.isEmpty ||
      trimmed.length > _maxCoverUrlLength ||
      controlCharactersPattern.hasMatch(trimmed)) {
    throw const FormatException('Invalid cover URL');
  }
  return trimmed;
}

/// Extracts a valid trimmed cover URL from an untrusted cached store product,
/// returning `null` when absent or invalid so provenance recording still succeeds.
String? normalizeCachedCoverUrl(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.length > _maxCoverUrlLength ||
      controlCharactersPattern.hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

int _toInt(Object? value) => switch (value) {
  int n => n,
  BigInt n => n.toInt(),
  num n => n.toInt(),
  _ => throw FormatException('Invalid integer column value: $value'),
};

final class EntrySourceRecord {
  EntrySourceRecord({
    required this.entryId,
    required this.store,
    required this.account,
    required this.productId,
    String? coverUrl,
    this.isAdult,
    DateTime? createdAt,
  }) : coverUrl = _validateCoverUrl(coverUrl),
       createdAt = (createdAt ?? DateTime.now()).toUtc() {
    _validateEntryId(entryId);
    if (!storeIdPattern.hasMatch(store)) {
      throw const FormatException('Invalid store ID');
    }
    if (!isValidStoreAccountId(account)) {
      throw const FormatException('Invalid account ID');
    }
    _validateProductId(productId);
  }

  final int entryId;
  final String store;
  final String account;
  final String productId;
  final String? coverUrl;
  final bool? isAdult;
  final DateTime createdAt;
}

abstract interface class EntrySourceRepository {
  Future<void> initialize();
  Future<void> upsert(EntrySourceRecord record);
  Future<EntrySourceRecord?> findByEntryId(int entryId);
  Future<Set<int>> findExistingEntryIds(Iterable<int> entryIds);
}

class PostgresEntrySourceStore implements EntrySourceRepository {
  PostgresEntrySourceStore(this.session);

  final Session session;

  @override
  Future<void> initialize() async {
    await session.db.unsafeQuery('''
CREATE TABLE IF NOT EXISTS vv_entry_source(
  entry_id bigint PRIMARY KEY REFERENCES library_entry(id) ON DELETE CASCADE,
  store text NOT NULL,
  account text NOT NULL,
  product_id text NOT NULL,
  cover_url text,
  is_adult boolean,
  created_at timestamptz NOT NULL DEFAULT now()
)
''');
  }

  @override
  Future<void> upsert(EntrySourceRecord record) async {
    await session.db.unsafeQuery(
      '''
INSERT INTO vv_entry_source(
  entry_id, store, account, product_id, cover_url, is_adult, created_at
) VALUES (
  @entryId, @store, @account, @productId, @coverUrl, @isAdult, @createdAt
)
ON CONFLICT (entry_id) DO UPDATE SET
  store = EXCLUDED.store,
  account = EXCLUDED.account,
  product_id = EXCLUDED.product_id,
  cover_url = EXCLUDED.cover_url,
  is_adult = EXCLUDED.is_adult
''',
      parameters: QueryParameters.named({
        'entryId': record.entryId,
        'store': record.store,
        'account': record.account,
        'productId': record.productId,
        'coverUrl': record.coverUrl,
        'isAdult': record.isAdult,
        'createdAt': record.createdAt.toUtc(),
      }),
    );
  }

  @override
  Future<EntrySourceRecord?> findByEntryId(int entryId) async {
    _validateEntryId(entryId);
    final rows = await session.db.unsafeQuery(
      'SELECT entry_id, store, account, product_id, cover_url, is_adult, created_at '
      'FROM vv_entry_source WHERE entry_id = @entryId',
      parameters: QueryParameters.named({'entryId': entryId}),
    );
    if (rows.isEmpty) return null;
    final map = rows.first.toColumnMap();
    final createdAt = map['created_at'];
    return EntrySourceRecord(
      entryId: _toInt(map['entry_id']),
      store: map['store'] as String,
      account: map['account'] as String,
      productId: map['product_id'] as String,
      coverUrl: map['cover_url'] as String?,
      isAdult: map['is_adult'] as bool?,
      createdAt: createdAt is DateTime
          ? createdAt.toUtc()
          : DateTime.parse(createdAt as String).toUtc(),
    );
  }

  @override
  Future<Set<int>> findExistingEntryIds(Iterable<int> entryIds) async {
    final ids = entryIds.toSet().toList();
    if (ids.isEmpty) return const {};
    for (final id in ids) {
      _validateEntryId(id);
    }
    final result = <int>{};
    for (var offset = 0; offset < ids.length; offset += 500) {
      final chunk = ids.skip(offset).take(500).toList();
      final params = <String, Object?>{};
      final placeholders = <String>[];
      for (var i = 0; i < chunk.length; i++) {
        final key = 'id$i';
        placeholders.add('@$key');
        params[key] = chunk[i];
      }
      final rows = await session.db.unsafeQuery(
        'SELECT entry_id FROM vv_entry_source '
        'WHERE entry_id IN (${placeholders.join(', ')})',
        parameters: QueryParameters.named(params),
      );
      for (final row in rows) {
        result.add(_toInt(row.toColumnMap()['entry_id']));
      }
    }
    return result;
  }
}

Future<EntrySourceRecord?> readEntrySource(Session session, int entryId) =>
    PostgresEntrySourceStore(session).findByEntryId(entryId);
