import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

import 'runner.dart';
import 'secret_store.dart';
import 'store_policy.dart';

class StoreCatalogCache {
  StoreCatalogCache({required this.secrets, required this.standardOnly});

  final ExtensionSecretStore secrets;
  final bool standardOnly;

  Future<void> clear(String id) async {
    final cache = secrets.extensionFile(id, 'purchases');
    if (await cache.exists()) {
      await cache.delete();
    }
  }

  Future<bool> exists(String id) =>
      secrets.extensionFile(id, 'purchases').exists();

  // Bind each cache to a specific provider, its current package, and policy.
  // Never publish a partial sync or serve a snapshot for revoked credentials.
  Future<Json> loadOrRefresh(
    Json data,
    bool refresh,
    Object? page, {
    required Future<Json> Function(String operation, Json input) run,
    String? requireProduct,
  }) async {
    final id = data['id'] as String;
    if (page is! int ||
        page < 1 ||
        page > 100 ||
        data['enabled'] != true ||
        secrets.secretKey == null ||
        await secrets.readCredential(data) == null) {
      throw StateError('Store unavailable');
    }
    final cache = secrets.extensionFile(id, 'purchases');
    final context = utf8.encode(
      jsonEncode([
        'catalog',
        secrets.secretContext(data),
        data['approval'],
        standardOnly,
      ]),
    );
    final Json catalog;
    final List<int> sealed;
    if (refresh) {
      final products = <String, Json>{};
      var size = 0;
      for (var cursor = 1; ; cursor++) {
        final response = await run('sync', {'page': cursor, 'bulk': true});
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
      final encrypted = await secrets.cipher.encrypt(
        utf8.encode(jsonEncode(catalog)),
        secretKey: secrets.secretKey!,
        aad: context,
      );
      sealed = encrypted.concatenation();
      await secrets.persistJson(cache, {'value': base64Encode(sealed)});
    } else {
      final value = jsonDecode(await cache.readAsString()) as Json;
      sealed = base64Decode(value['value'] as String);
      final box = SecretBox.fromConcatenation(
        sealed,
        nonceLength: 12,
        macLength: 16,
      );
      final bytes = await secrets.cipher.decrypt(
        box,
        secretKey: secrets.secretKey!,
        aad: context,
      );
      catalog = jsonDecode(utf8.decode(bytes)) as Json;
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
