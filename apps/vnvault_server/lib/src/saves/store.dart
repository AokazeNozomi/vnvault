import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../filesystem/random_token.dart';
import '../generated/protocol.dart';

const _chunkBytes = 8192;
const _snapshotLimit = 32 * 1024 * 1024;

final class _Checksum implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

Future<String> saveForOwner(
  Session session,
  String? owner,
  int id,
  String request,
) async {
  if (owner == null ||
      id < 1 ||
      request.length > 14000 ||
      await LibraryEntry.db.findById(session, id) == null) {
    return '{"error":"denied"}';
  }
  try {
    final payload = jsonDecode(request);
    if (payload is! Map<String, dynamic>) throw const FormatException();
    return jsonEncode(await SaveStore(session, owner, id).handle(payload));
  } on FormatException {
    return '{"error":"invalid"}';
  }
}

/// PostgreSQL owns both the bytes and the revision history. Locking the owner
/// and game together serializes promotion even across different app processes.
class SaveStore {
  SaveStore(this.session, String user, int game)
    : owner = sha256.convert(utf8.encode(jsonEncode([user, game]))).toString();
  final Session session;
  final String owner;

  Future<Map<String, Object?>> handle(Map<String, dynamic> input) async {
    final op = input['op'];
    if (op is! String ||
        !const {'history', 'read', 'begin', 'write', 'commit'}.contains(op)) {
      throw const FormatException();
    }
    if (op == 'history') {
      final records = await SaveRecord.db.find(
        session,
        where: (r) => r.ownerKey.equals(owner) & r.status.notEquals('pending'),
        orderBy: (r) => r.createdAt,
      );
      return {'history': records.reversed.map(_summary).toList()};
    }
    if (op == 'read') {
      final record = await _record(input);
      if (record == null || record.status == 'pending') {
        throw const FormatException();
      }
      final part = _index(input, record);
      final block = await SaveBlock.db.findFirstRow(
        session,
        where: (b) =>
            b.revision.equals(record.revision) & b.blockNumber.equals(part),
      );
      if (block == null) throw const FormatException();
      return {'payload': block.payload};
    }
    return session.db.transaction((tx) async {
      await session.db.unsafeQuery(
        'SELECT 1 FROM pg_advisory_xact_lock(hashtextextended(@owner, 0))',
        parameters: QueryParameters.named({'owner': owner}),
        transaction: tx,
      );
      if (op == 'begin') return _begin(input, tx);
      final record = await _record(input, tx);
      if (record == null) throw const FormatException();
      if (op == 'commit' && record.status != 'pending') return _summary(record);
      if (record.status != 'pending') throw const FormatException();
      if (op == 'write') {
        final part = _index(input, record);
        final payload = input['payload'];
        final expected = min(
          record.byteCount - part * _chunkBytes,
          _chunkBytes,
        );
        if (payload is! String || base64Decode(payload).length != expected) {
          throw const FormatException();
        }
        await SaveBlock.db.upsert(
          session,
          [
            SaveBlock(
              revision: record.revision,
              blockNumber: part,
              payload: payload,
            ),
          ],
          conflictColumns: (b) => [b.revision, b.blockNumber],
          updateColumns: (b) => [b.payload],
          transaction: tx,
        );
        return {'ok': true};
      }
      try {
        return await _commit(record, tx);
      } on FormatException {
        // Consume a malformed upload in the same transaction. Throwing here
        // would roll back deletion and permit endless rehashing of the body.
        await _discard(record, tx);
        return {'error': 'invalid'};
      }
    });
  }

  Future<void> _discard(SaveRecord record, Transaction tx) async {
    await SaveBlock.db.deleteWhere(
      session,
      where: (b) => b.revision.equals(record.revision),
      noReturn: true,
      transaction: tx,
    );
    await SaveRecord.db.deleteRow(session, record, transaction: tx);
  }

  Future<SaveRecord?> _record(Map<String, dynamic> input, [Transaction? tx]) {
    final id = input['id'];
    if (id is! String || !sha256HexPattern.hasMatch(id)) {
      throw const FormatException();
    }
    return SaveRecord.db.findFirstRow(
      session,
      where: (r) => r.ownerKey.equals(owner) & r.revision.equals(id),
      transaction: tx,
    );
  }

  int _index(Map<String, dynamic> input, SaveRecord record) {
    final part = input['part'];
    if (part is! int ||
        part < 0 ||
        part >= (record.byteCount + _chunkBytes - 1) ~/ _chunkBytes) {
      throw const FormatException();
    }
    return part;
  }

  Future<Map<String, Object?>> _begin(
    Map<String, dynamic> input,
    Transaction tx,
  ) async {
    final digest = input['digest'];
    final parent = input['parent'];
    final bytes = input['bytes'];
    final files = input['files'];
    if (digest is! String ||
        !sha256HexPattern.hasMatch(digest) ||
        (parent != null &&
            (parent is! String || !sha256HexPattern.hasMatch(parent))) ||
        bytes is! int ||
        bytes < 1 ||
        bytes > _snapshotLimit ||
        files is! int ||
        files < 1 ||
        files > 4096) {
      throw const FormatException();
    }
    if (parent != null) {
      final base = await _record({'id': parent}, tx);
      if (base == null || base.status == 'pending') {
        throw const FormatException();
      }
    }
    final now = DateTime.now().toUtc();
    final expired = now.subtract(const Duration(days: 1));
    final pending = await SaveRecord.db.find(
      session,
      where: (r) => r.ownerKey.equals(owner) & r.status.equals('pending'),
      transaction: tx,
    );
    var count = 0;
    for (final stale in pending) {
      if (stale.createdAt.isBefore(expired)) {
        await _discard(stale, tx);
      } else {
        count++;
      }
    }
    if (count >= 8) return {'error': 'pendingLimit'};
    final quota = await session.db.unsafeQuery(
      'SELECT count(*), CAST(coalesce(sum("byteCount"),0) AS bigint) '
      'FROM save_record WHERE "ownerKey"=@owner',
      parameters: QueryParameters.named({'owner': owner}),
      transaction: tx,
    );
    if ((quota.single[0] as int) >= 1024 ||
        (quota.single[1] as int) + bytes > 1024 * 1024 * 1024) {
      return {'error': 'storageLimit'};
    }
    final id = randomHexToken(32);
    await SaveRecord.db.insertRow(
      session,
      SaveRecord(
        ownerKey: owner,
        revision: id,
        parent: parent as String?,
        digest: digest,
        createdAt: now,
        byteCount: bytes,
        fileCount: files,
        status: 'pending',
      ),
      transaction: tx,
    );
    return {'id': id};
  }

  Future<Map<String, Object?>> _commit(
    SaveRecord record,
    Transaction tx,
  ) async {
    final checksum = _Checksum();
    final builder = sha256.startChunkedConversion(checksum);
    var length = 0;
    var part = 0;
    while (length < record.byteCount) {
      final blocks = await SaveBlock.db.find(
        session,
        where: (b) =>
            b.revision.equals(record.revision) & (b.blockNumber >= part),
        orderBy: (b) => b.blockNumber,
        limit: 128,
        transaction: tx,
      );
      if (blocks.isEmpty) throw const FormatException();
      for (final block in blocks) {
        if (block.blockNumber != part++) throw const FormatException();
        final bytes = base64Decode(block.payload);
        length += bytes.length;
        builder.add(bytes);
      }
    }
    builder.close();
    if (length != record.byteCount ||
        checksum.value.toString() != record.digest) {
      throw const FormatException();
    }
    final head = await SaveRecord.db.findFirstRow(
      session,
      where: (r) => r.ownerKey.equals(owner) & r.status.equals('current'),
      transaction: tx,
    );
    if (head?.revision == record.parent) {
      if (head != null) {
        head.status = 'previous';
        await SaveRecord.db.updateRow(session, head, transaction: tx);
      }
      record.status = 'current';
    } else {
      record.status = 'conflict';
    }
    record.createdAt = DateTime.now().toUtc();
    await SaveRecord.db.updateRow(session, record, transaction: tx);
    return _summary(record);
  }

  Map<String, Object?> _summary(SaveRecord record) => {
    'id': record.revision,
    'parent': record.parent,
    'digest': record.digest,
    'createdAt': record.createdAt.toUtc().toIso8601String(),
    'bytes': record.byteCount,
    'files': record.fileCount,
    'current': record.status == 'current',
    'conflict': record.status == 'conflict',
  };
}
