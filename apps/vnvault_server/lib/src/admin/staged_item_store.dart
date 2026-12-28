import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../extensions/domain/types.dart';
import '../filesystem/build_paths.dart';

const validStagedAttentionReasons = {
  'destinationExists',
  'patchOrNonGame',
  'importFailed',
};

const _maxStagedFieldLength = 512;

void _validateJobId(String jobId) {
  if (!jobIdPattern.hasMatch(jobId)) {
    throw const FormatException('Invalid job ID');
  }
}

void _validateAttentionReason(String? reason) {
  if (reason != null && !validStagedAttentionReasons.contains(reason)) {
    throw const FormatException('Invalid attention reason');
  }
}

void _validateBoundedText(String value, String label) {
  if (value.trim().isEmpty ||
      value.length > _maxStagedFieldLength ||
      controlCharactersPattern.hasMatch(value)) {
    throw FormatException('Invalid $label');
  }
}

final class StagedItemRecord {
  StagedItemRecord({
    required this.jobId,
    required this.sha256,
    required this.title,
    required this.store,
    required this.account,
    required this.productId,
    this.attentionReason,
    DateTime? createdAt,
  }) : createdAt = (createdAt ?? DateTime.now()).toUtc() {
    _validateJobId(jobId);
    if (!isSha256Hex(sha256)) {
      throw const FormatException('Invalid SHA-256 digest');
    }
    _validateBoundedText(title, 'title');
    if (!storeIdPattern.hasMatch(store)) {
      throw const FormatException('Invalid store ID');
    }
    if (!isValidStoreAccountId(account)) {
      throw const FormatException('Invalid account ID');
    }
    _validateBoundedText(productId, 'product ID');
    _validateAttentionReason(attentionReason);
  }

  final String jobId;
  final String sha256;
  final String title;
  final String store;
  final String account;
  final String productId;
  final String? attentionReason;
  final DateTime createdAt;

  StagedItemRecord copyWith({
    String? attentionReason,
    bool clearAttentionReason = false,
  }) => StagedItemRecord(
    jobId: jobId,
    sha256: sha256,
    title: title,
    store: store,
    account: account,
    productId: productId,
    attentionReason: clearAttentionReason
        ? null
        : (attentionReason ?? this.attentionReason),
    createdAt: createdAt,
  );
}

abstract interface class StagedItemRepository {
  Future<void> initialize();
  Future<void> upsert(StagedItemRecord record);
  Future<Map<String, StagedItemRecord>> findByJobIds(Iterable<String> jobIds);
  Future<void> setAttentionReason(String jobId, String? reason);
  Future<void> delete(String jobId);
  Future<int> countAttention();
}

class PostgresStagedItemStore implements StagedItemRepository {
  PostgresStagedItemStore(this.session);

  final Session session;

  @override
  Future<void> initialize() async {
    await session.db.unsafeQuery('''
CREATE TABLE IF NOT EXISTS vv_staged_item(
  job_id text PRIMARY KEY,
  sha256 text NOT NULL,
  title text NOT NULL,
  store text NOT NULL,
  account text NOT NULL,
  product_id text NOT NULL,
  attention_reason text,
  created_at timestamptz NOT NULL DEFAULT now()
)
''');
  }

  @override
  Future<void> upsert(StagedItemRecord record) async {
    await session.db.unsafeQuery(
      '''
INSERT INTO vv_staged_item(
  job_id, sha256, title, store, account, product_id, attention_reason, created_at
) VALUES (
  @jobId, @sha256, @title, @store, @account, @productId, @attentionReason, @createdAt
)
ON CONFLICT (job_id) DO UPDATE SET
  sha256 = EXCLUDED.sha256,
  title = EXCLUDED.title,
  store = EXCLUDED.store,
  account = EXCLUDED.account,
  product_id = EXCLUDED.product_id,
  attention_reason = EXCLUDED.attention_reason
''',
      parameters: QueryParameters.named({
        'jobId': record.jobId,
        'sha256': record.sha256,
        'title': record.title,
        'store': record.store,
        'account': record.account,
        'productId': record.productId,
        'attentionReason': record.attentionReason,
        'createdAt': record.createdAt.toUtc(),
      }),
    );
  }

  @override
  Future<Map<String, StagedItemRecord>> findByJobIds(
    Iterable<String> jobIds,
  ) async {
    final ids = jobIds.toSet().toList();
    if (ids.isEmpty) return const {};
    for (final id in ids) {
      _validateJobId(id);
    }
    final result = <String, StagedItemRecord>{};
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
        'SELECT job_id, sha256, title, store, account, product_id, '
        'attention_reason, created_at '
        'FROM vv_staged_item WHERE job_id IN (${placeholders.join(', ')})',
        parameters: QueryParameters.named(params),
      );
      for (final row in rows) {
        final map = row.toColumnMap();
        final createdAt = map['created_at'];
        final record = StagedItemRecord(
          jobId: map['job_id'] as String,
          sha256: map['sha256'] as String,
          title: map['title'] as String,
          store: map['store'] as String,
          account: map['account'] as String,
          productId: map['product_id'] as String,
          attentionReason: map['attention_reason'] as String?,
          createdAt: createdAt is DateTime
              ? createdAt.toUtc()
              : DateTime.parse(createdAt as String).toUtc(),
        );
        result[record.jobId] = record;
      }
    }
    return result;
  }

  @override
  Future<void> setAttentionReason(String jobId, String? reason) async {
    _validateJobId(jobId);
    _validateAttentionReason(reason);
    await session.db.unsafeQuery(
      'UPDATE vv_staged_item SET attention_reason = @reason WHERE job_id = @jobId',
      parameters: QueryParameters.named({'jobId': jobId, 'reason': reason}),
    );
  }

  @override
  Future<void> delete(String jobId) async {
    _validateJobId(jobId);
    await session.db.unsafeQuery(
      'DELETE FROM vv_staged_item WHERE job_id = @jobId',
      parameters: QueryParameters.named({'jobId': jobId}),
    );
  }

  @override
  Future<int> countAttention() async {
    final rows = await session.db.unsafeQuery(
      'SELECT COUNT(*)::int AS total FROM vv_staged_item '
      'WHERE attention_reason IS NOT NULL',
    );
    if (rows.isEmpty) return 0;
    final value = rows.first.toColumnMap()['total'];
    return switch (value) {
      int count => count,
      BigInt count => count.toInt(),
      num count => count.toInt(),
      _ => 0,
    };
  }
}
