/// Store OAuth start, owned purchase catalog, and upload models.
library;

import '../../core/json.dart';

class StoreOAuthStart {
  const StoreOAuthStart({required this.authorizeUrl, this.state});

  factory StoreOAuthStart.fromJson(Json json) => StoreOAuthStart(
    authorizeUrl: json.field('authorizeUrl'),
    state: json['state'] is String ? json['state'] as String : null,
  );

  final String authorizeUrl;
  final String? state;
}

class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.title,
    required this.canDownload,
  });

  factory StoreProduct.fromJson(Json json) => StoreProduct(
    id: json.field('id'),
    title: json.field('title'),
    canDownload: json['canDownload'] != false,
  );

  final String id;
  final String title;
  final bool canDownload;
}

class StoreCatalog {
  const StoreCatalog({
    required this.items,
    required this.more,
    required this.syncedAt,
    required this.snapshot,
  });

  factory StoreCatalog.fromJson(Json json) => StoreCatalog(
    items: json.rows('items').map(StoreProduct.fromJson).toList(),
    more: json['more'] == true,
    syncedAt: json.field('syncedAt'),
    snapshot: json.field('snapshot'),
  );

  final List<StoreProduct> items;
  final bool more;
  final String syncedAt;
  final String snapshot;
}

class StoreUpload {
  const StoreUpload({required this.id, required this.title, this.size});

  factory StoreUpload.fromJson(Json json) => StoreUpload(
    id: json.field('id'),
    title: json.field('title'),
    size: json['size'] is num ? json['size'] as num : null,
  );

  final String id;
  final String title;
  final num? size;
}

class StoreUploads {
  const StoreUploads({required this.items});

  factory StoreUploads.fromJson(Json json) => StoreUploads(
    items: json.rows('items').map(StoreUpload.fromJson).toList(),
  );

  final List<StoreUpload> items;
}

sealed class StoreCredentialSaveResult {
  const StoreCredentialSaveResult();

  factory StoreCredentialSaveResult.fromJson(Json json) {
    if (json['twoFactorRequired'] != true) {
      return const StoreCredentialSaved();
    }
    final state = json['state'];
    if (state is! String || state.trim().isEmpty) {
      throw const FormatException('Expected a non-empty string for "state"');
    }
    final rawMethods = json['methods'];
    final methods = rawMethods is List
        ? rawMethods
              .whereType<String>()
              .map((method) => method.trim())
              .where((method) => method.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    return StoreTwoFactorRequired(
      state: state,
      methods: methods.isEmpty ? const ['email'] : methods,
    );
  }
}

final class StoreCredentialSaved extends StoreCredentialSaveResult {
  const StoreCredentialSaved();
}

final class StoreTwoFactorRequired extends StoreCredentialSaveResult {
  const StoreTwoFactorRequired({required this.state, required this.methods});

  final String state;
  final List<String> methods;
}
