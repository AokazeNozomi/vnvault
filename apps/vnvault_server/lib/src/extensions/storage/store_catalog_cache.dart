import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:vnvault_client/validation.dart';

import '../domain/store_policy.dart';
import '../domain/types.dart';
import '../runtime/quickjs_worker.dart';
import 'secret_store.dart';

class StoreCatalogCache {
  StoreCatalogCache({required this.secrets, required this.standardOnly});

  final ExtensionSecretStore secrets;
  final bool standardOnly;

  Future<void> clear(
    String id, {
    String accountId = defaultStoreAccountId,
  }) async {
    final cache = secrets.purchasesFile(id, accountId: accountId);
    if (await cache.exists()) {
      await cache.delete();
    }
  }

  Future<void> clearAll(String id) =>
      secrets.deleteAccountFiles(id, 'purchases');

  Future<bool> exists(String id, {String accountId = defaultStoreAccountId}) =>
      secrets.purchasesFile(id, accountId: accountId).exists();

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
        'items': products.values.toList(),
        'syncedAt': DateTime.now().toUtc().toIso8601String(),
      };
      sealed = await secrets.writeSealed(
        cache,
        jsonEncode(catalog),
        aad: context,
      );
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
