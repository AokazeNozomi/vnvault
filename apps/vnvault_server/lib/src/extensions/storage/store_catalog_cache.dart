import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:vnvault_client/validation.dart';

import '../domain/store_policy.dart';
import '../domain/types.dart';
import '../runtime/quickjs_worker.dart';
import 'secret_store.dart';

typedef _CachedSlice = ({
  String approval,
  DateTime modified,
  int size,
  Map<String, Json> byId,
});

class StoreCatalogCache {
  StoreCatalogCache({required this.secrets, required this.standardOnly});

  static const _maxCachedSlices = 32;
  static const _catalogSchemaVersion = 2;

  final ExtensionSecretStore secrets;
  final bool standardOnly;
  final _slices = <String, _CachedSlice>{};

  String _sliceKey(String id, String accountId) =>
      '$id:$accountId:$standardOnly';

  void _rememberSlice(
    String id,
    String accountId,
    String approval,
    FileStat stat,
    Map<String, Json> byId,
  ) {
    final key = _sliceKey(id, accountId);
    _slices.remove(key);
    _slices[key] = (
      approval: approval,
      modified: stat.modified,
      size: stat.size,
      byId: byId,
    );
    while (_slices.length > _maxCachedSlices) {
      _slices.remove(_slices.keys.first);
    }
  }

  Future<void> clear(
    String id, {
    String accountId = defaultStoreAccountId,
  }) async {
    _slices.remove(_sliceKey(id, accountId));
    final cache = secrets.purchasesFile(id, accountId: accountId);
    if (await cache.exists()) {
      await cache.delete();
    }
  }

  Future<void> clearAll(String id) {
    _slices.removeWhere((key, _) => key.startsWith('$id:'));
    return secrets.deleteAccountFiles(id, 'purchases');
  }

  Future<bool> exists(String id, {String accountId = defaultStoreAccountId}) =>
      secrets.purchasesFile(id, accountId: accountId).exists();

  /// Loads and caches the decrypted product map for a store account without
  /// checking or clearing `schemaVersion`, so legacy v1 caches stay readable.
  /// Returns `null` when unavailable, disabled, unconfigured, or corrupted.
  Future<Map<String, Json>?> _loadCachedSlice(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) async {
    final id = data['id'] as String?;
    final approval = data['approval'] as String?;
    if (id == null ||
        approval == null ||
        !isValidStoreAccountId(accountId) ||
        data['enabled'] != true ||
        secrets.secretKey == null) {
      return null;
    }
    try {
      final secret = secrets.secretFile(id, accountId: accountId);
      final cache = secrets.purchasesFile(id, accountId: accountId);
      if (await FileSystemEntity.type(secret.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await FileSystemEntity.type(cache.path, followLinks: false) !=
              FileSystemEntityType.file) {
        _slices.remove(_sliceKey(id, accountId));
        return null;
      }
      final stat = await cache.stat();
      final key = _sliceKey(id, accountId);
      final existing = _slices.remove(key);
      if (existing != null &&
          existing.approval == approval &&
          existing.modified == stat.modified &&
          existing.size == stat.size) {
        _slices[key] = existing;
        return existing.byId;
      }
      if (await secrets.readCredential(data, accountId: accountId) == null) {
        return null;
      }
      final context = utf8.encode(
        jsonEncode([
          'catalog',
          secrets.secretContext(data, accountId: accountId),
          approval,
          standardOnly,
        ]),
      );
      final loaded = await secrets.readSealedWithBytes(cache, aad: context);
      if (loaded == null) return null;
      final decoded = jsonDecode(loaded.plaintext) as Json;
      final rows = decoded['items'] as List<dynamic>;
      final byId = <String, Json>{};
      for (final row in rows) {
        if (row is Json && row['id'] is String) {
          byId[row['id'] as String] = row;
        }
      }
      _rememberSlice(id, accountId, approval, stat, byId);
      return byId;
    } on SecretBoxAuthenticationError {
      _slices.remove(_sliceKey(id, accountId));
      return null;
    } on FormatException {
      _slices.remove(_sliceKey(id, accountId));
      return null;
    } on FileSystemException {
      _slices.remove(_sliceKey(id, accountId));
      return null;
    } on TypeError {
      _slices.remove(_sliceKey(id, accountId));
      return null;
    } on StateError {
      _slices.remove(_sliceKey(id, accountId));
      return null;
    }
  }

  /// Looks up a single product in the encrypted store catalog cache without
  /// decrypting the entire snapshot on every artwork tile request.
  /// Returns `null` when unavailable, disabled, unconfigured, or corrupted.
  Future<Json?> findCachedProduct(
    Json data,
    String productId, {
    String accountId = defaultStoreAccountId,
  }) async => (await _loadCachedSlice(data, accountId: accountId))?[productId];

  /// Returns all cached products for a store account without clearing legacy
  /// v1 caches. Returns an empty list when unavailable or corrupted.
  Future<List<Json>> readCachedProducts(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) async =>
      (await _loadCachedSlice(data, accountId: accountId))?.values.toList() ??
      const [];

  Json _emptyCatalog() => <String, dynamic>{
    'items': <Json>[],
    'more': false,
    'syncedAt': '',
    'snapshot': '',
  };

  // Bind each cache to a specific provider, account, package, and policy.
  // Never publish a partial sync or serve a snapshot for revoked credentials.
  Future<Json> loadOrRefresh(
    Json data,
    bool refresh,
    Object? page, {
    String accountId = defaultStoreAccountId,
    required Future<Json> Function(String operation, Json input) run,
    String? requireProduct,
  }) async {
    final id = data['id'] as String;
    if (!isValidStoreAccountId(accountId) ||
        page is! int ||
        page < 1 ||
        page > 100 ||
        data['enabled'] != true ||
        secrets.secretKey == null ||
        await secrets.readCredential(data, accountId: accountId) == null) {
      throw StateError('Store unavailable');
    }
    final cache = secrets.purchasesFile(id, accountId: accountId);
    final context = utf8.encode(
      jsonEncode([
        'catalog',
        secrets.secretContext(data, accountId: accountId),
        data['approval'],
        standardOnly,
      ]),
    );
    final Json catalog;
    final List<int> sealed;
    if (refresh) {
      final products = <String, Json>{};
      var size = 0;
      Object? cursorState;
      for (var cursor = 1; ; cursor++) {
        final response = await run('sync', {
          'page': cursor,
          'bulk': true,
          'cursor': ?cursorState,
        });
        cursorState = response['cursor'];
        final batch = (response['items'] as List<dynamic>).cast<Json>();
        final previous = products.length;
        for (final item in batch) {
          final key = item['id'] as String;
          size += utf8.encode(jsonEncode(item)).length;
          if (size > ExtensionWorker.maxBytes ||
              key.trim().isEmpty ||
              (item['title'] as String).trim().isEmpty ||
              (products.length >= 10000 && !products.containsKey(key))) {
            throw StateError('Invalid or oversized catalog');
          }
          products[key] = item;
        }
        if (response['more'] == false) break;
        // itch.io permits multiple keys per game and paginates until an
        // empty page. A short or duplicate-only page can precede new keys.
        final policy = BundledStorePolicy.of(data);
        final ownedKeys = policy?.allowsEmptyDuplicatePages ?? false;
        final filteredPage =
            (policy?.allowsEmptyFilteredPages ?? false) &&
            standardOnly &&
            batch.isEmpty;
        if (response['more'] != true ||
            cursor >= (ownedKeys ? 101 : 100) ||
            (!ownedKeys && !filteredPage && previous == products.length)) {
          throw StateError('Incomplete catalog');
        }
      }
      catalog = {
        'schemaVersion': _catalogSchemaVersion,
        'items': products.values.toList(),
        'syncedAt': DateTime.now().toUtc().toIso8601String(),
      };
      sealed = await secrets.writeSealed(
        cache,
        jsonEncode(catalog),
        aad: context,
      );
      final approval = data['approval'];
      if (approval is String) {
        final stat = await cache.stat();
        _rememberSlice(id, accountId, approval, stat, products);
      }
    } else {
      final ({String plaintext, List<int> sealed})? loaded;
      final Json decoded;
      try {
        loaded = await secrets.readSealedWithBytes(cache, aad: context);
        if (loaded == null) {
          if (requireProduct != null) {
            throw StateError('Store unavailable');
          }
          return _emptyCatalog();
        }
        decoded = jsonDecode(loaded.plaintext) as Json;
      } on SecretBoxAuthenticationError {
        if (requireProduct != null) {
          throw StateError('Store unavailable');
        }
        await clear(id, accountId: accountId);
        return _emptyCatalog();
      } on FormatException {
        if (requireProduct != null) {
          throw StateError('Store unavailable');
        }
        await clear(id, accountId: accountId);
        return _emptyCatalog();
      } on FileSystemException {
        if (requireProduct != null) {
          throw StateError('Store unavailable');
        }
        await clear(id, accountId: accountId);
        return _emptyCatalog();
      } on TypeError {
        if (requireProduct != null) {
          throw StateError('Store unavailable');
        }
        await clear(id, accountId: accountId);
        return _emptyCatalog();
      }
      if (decoded['schemaVersion'] != _catalogSchemaVersion) {
        if (requireProduct != null) {
          throw StateError('Store unavailable');
        }
        await clear(id, accountId: accountId);
        return _emptyCatalog();
      }
      sealed = loaded.sealed;
      catalog = decoded;
    }
    final rows = catalog['items'] as List<dynamic>;
    final selected = requireProduct == null
        ? null
        : rows.cast<Json>().singleWhere((row) => row['id'] == requireProduct);
    return {
      'selected': ?selected,
      'items': rows.skip((page - 1) * 100).take(100).toList(),
      'more': rows.length > page * 100,
      'syncedAt': catalog['syncedAt'],
      'snapshot': sha256.convert(sealed).toString(),
    };
  }
}
