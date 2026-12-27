import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import '../domain/types.dart';
import 'secret_store.dart';

/// Non-secret metadata for a single configured account under a store extension.
final class StoreAccountRecord {
  const StoreAccountRecord({required this.id, this.label = ''});

  final String id;
  final String label;

  factory StoreAccountRecord.fromJson(Json json) {
    final id = json['id'];
    final label = json['label'] ?? '';
    if (id is! String ||
        !isValidStoreAccountId(id) ||
        label is! String ||
        !isValidStoreAccountLabel(label)) {
      throw const FormatException('Invalid store account record');
    }
    return StoreAccountRecord(id: id, label: label.trim());
  }

  Map<String, String> toJson() => {'id': id, 'label': label};
}

/// Atomic persistence for `<id>.accounts.json` per store extension.
///
/// Legacy single-account installations without a registry file implicitly
/// expose the `'default'` account whenever `<id>.secret` exists.
final class StoreAccountRegistry {
  StoreAccountRegistry(this._secrets);

  static const maxAccounts = maxStoreAccounts;

  final ExtensionSecretStore _secrets;

  File _file(String id) => _secrets.extensionFile(id, 'accounts.json');

  Future<List<StoreAccountRecord>> list(
    String id, {
    required bool hasDefaultSecret,
  }) async {
    final file = _file(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return hasDefaultSecret
          ? const [StoreAccountRecord(id: defaultStoreAccountId)]
          : const [];
    }
    if (type != FileSystemEntityType.file) {
      throw StateError('Invalid store account registry');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> || decoded['accounts'] is! List) {
      throw StateError('Invalid store account registry');
    }
    final rows = decoded['accounts'] as List<dynamic>;
    if (rows.length > maxAccounts) {
      throw StateError('Invalid store account registry');
    }
    final records = <StoreAccountRecord>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw StateError('Invalid store account registry');
      }
      final record = StoreAccountRecord.fromJson(row);
      if (!seen.add(record.id)) {
        throw StateError('Invalid store account registry');
      }
      records.add(record);
    }
    if (hasDefaultSecret && !seen.contains(defaultStoreAccountId)) {
      records.insert(0, const StoreAccountRecord(id: defaultStoreAccountId));
    }
    if (records.length > maxAccounts) {
      throw StateError('Invalid store account registry');
    }
    return records;
  }

  Future<void> upsert(
    String id,
    StoreAccountRecord record, {
    required bool hasDefaultSecret,
  }) async {
    if (!isValidStoreAccountId(record.id) ||
        !isValidStoreAccountLabel(record.label)) {
      throw const FormatException('Invalid store account record');
    }
    final current = await list(id, hasDefaultSecret: hasDefaultSecret);
    final updated = <StoreAccountRecord>[];
    var replaced = false;
    for (final item in current) {
      if (item.id == record.id) {
        updated.add(
          StoreAccountRecord(id: record.id, label: record.label.trim()),
        );
        replaced = true;
      } else {
        updated.add(item);
      }
    }
    if (!replaced) {
      updated.add(
        StoreAccountRecord(id: record.id, label: record.label.trim()),
      );
    }
    if (updated.length > maxAccounts) {
      throw StateError('Store account limit reached');
    }
    await _secrets.persistJson(_file(id), {
      'accounts': updated.map((item) => item.toJson()).toList(),
    });
  }

  Future<void> remove(
    String id,
    String accountId, {
    required bool hasDefaultSecret,
  }) async {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    final file = _file(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.file) {
      throw StateError('Invalid store account registry');
    }
    final current = await list(id, hasDefaultSecret: hasDefaultSecret);
    final remaining = current.where((item) => item.id != accountId).toList();
    if (remaining.isEmpty) {
      await file.delete();
    } else {
      await _secrets.persistJson(file, {
        'accounts': remaining.map((item) => item.toJson()).toList(),
      });
    }
  }

  Future<void> delete(String id) async {
    final file = _file(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.file) {
      throw StateError('Invalid store account registry');
    }
    await file.delete();
  }

  Future<String?> digest(String id) async {
    final file = _file(id);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    return switch (type) {
      FileSystemEntityType.notFound => null,
      FileSystemEntityType.file =>
        (await sha256.bind(file.openRead()).first).toString(),
      _ => throw StateError('Invalid store account registry'),
    };
  }
}
