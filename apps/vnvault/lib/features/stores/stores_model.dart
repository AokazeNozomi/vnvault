import 'package:flutter/foundation.dart';
import 'package:vnvault_client/validation.dart' show defaultStoreAccountId;

import '../../core/json.dart';
import '../../core/shelf_entry.dart';

/// Represents a configured account linked to a store extension.
@immutable
class StoreAccountInfo {
  const StoreAccountInfo({
    required this.id,
    required this.label,
    required this.configured,
  });

  factory StoreAccountInfo.fromJson(Map<String, dynamic> json) =>
      StoreAccountInfo(
        id: json['id'] is String && (json['id'] as String).isNotEmpty
            ? json['id'] as String
            : defaultStoreAccountId,
        label: json['label'] is String ? json['label'] as String : '',
        configured: json['configured'] == true,
      );

  final String id;
  final String label;
  final bool configured;

  String get displayName => label.isNotEmpty ? label : id;
}

/// Represents a linked & enabled server store extension exposed in the sidebar.
@immutable
class LinkedStore {
  const LinkedStore({
    required this.id,
    required this.name,
    this.accounts = const [],
  });

  factory LinkedStore.fromExtensionJson(Map<String, dynamic> json) {
    final rawAccounts = json['accounts'];
    final accounts = rawAccounts is List
        ? rawAccounts
              .whereType<Map<String, dynamic>>()
              .map(StoreAccountInfo.fromJson)
              .where((a) => a.configured)
              .toList(growable: false)
        : const <StoreAccountInfo>[];
    final id = json['id'] is String ? json['id'] as String : '';
    final name = json['name'] is String && (json['name'] as String).isNotEmpty
        ? json['name'] as String
        : id;
    return LinkedStore(id: id, name: name, accounts: accounts);
  }

  final String id;
  final String name;
  final List<StoreAccountInfo> accounts;

  bool get isSteam => id.toLowerCase().contains('steam');

  /// Configured accounts to fetch from; falls back to the default account when
  /// the store extension does not advertise named sub-accounts.
  List<StoreAccountInfo> get effectiveAccounts => accounts.isNotEmpty
      ? accounts
      : const [
          StoreAccountInfo(
            id: defaultStoreAccountId,
            label: '',
            configured: true,
          ),
        ];
}

/// Cached catalog slice for one store across its accounts.
@immutable
class StoreCatalogSlice {
  const StoreCatalogSlice({
    this.items = const [],
    this.hiddenKeys = const {},
    this.syncedAt = '',
    this.loading = false,
    this.syncing = false,
    this.hasSynced = false,
    this.error,
  });

  final List<StoreShelfEntry> items;

  /// Keys encoded as `'$accountId:$productId'`.
  final Set<String> hiddenKeys;
  final String syncedAt;
  final bool loading;
  final bool syncing;
  final bool hasSynced;
  final String? error;

  static String hiddenKey(String accountId, String productId) =>
      '$accountId:$productId';

  int get hiddenCount => hiddenKeys.length;

  StoreCatalogSlice copyWith({
    List<StoreShelfEntry>? items,
    Set<String>? hiddenKeys,
    String? syncedAt,
    bool? loading,
    bool? syncing,
    bool? hasSynced,
    String? error,
    bool clearError = false,
  }) => StoreCatalogSlice(
    items: items ?? this.items,
    hiddenKeys: hiddenKeys ?? this.hiddenKeys,
    syncedAt: syncedAt ?? this.syncedAt,
    loading: loading ?? this.loading,
    syncing: syncing ?? this.syncing,
    hasSynced: hasSynced ?? this.hasSynced,
    error: clearError ? null : (error ?? this.error),
  );
}

@immutable
class StoresState {
  const StoresState({
    this.stores = const [],
    this.catalogs = const {},
    this.loadingStores = false,
    this.error,
  });

  final List<LinkedStore> stores;
  final Map<String, StoreCatalogSlice> catalogs;
  final bool loadingStores;
  final String? error;

  StoreCatalogSlice catalogFor(String storeId) =>
      catalogs[storeId] ?? const StoreCatalogSlice();

  StoresState copyWith({
    List<LinkedStore>? stores,
    Map<String, StoreCatalogSlice>? catalogs,
    bool? loadingStores,
    String? error,
    bool clearError = false,
  }) => StoresState(
    stores: stores ?? this.stores,
    catalogs: catalogs ?? this.catalogs,
    loadingStores: loadingStores ?? this.loadingStores,
    error: clearError ? null : (error ?? this.error),
  );
}

/// OAuth authorization start payload returned by `startStoreOAuth`.
class StoreOAuthStart {
  const StoreOAuthStart({required this.authorizeUrl, this.state});

  factory StoreOAuthStart.fromJson(Json json) => StoreOAuthStart(
    authorizeUrl: json.field('authorizeUrl'),
    state: json['state'] is String ? json['state'] as String : null,
  );

  final String authorizeUrl;
  final String? state;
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
    final rawMode = json['mode'];
    final isMagicLink = rawMode == 'magic_link';
    int? pairingNumber;
    if (isMagicLink) {
      final rawPairingNumber = json['pairingNumber'];
      if (rawPairingNumber is! int ||
          rawPairingNumber < 10 ||
          rawPairingNumber > 99) {
        throw const FormatException(
          'Expected an integer pairingNumber in 10..99 for "magic_link" mode',
        );
      }
      pairingNumber = rawPairingNumber;
    }
    return StoreTwoFactorRequired(
      state: state,
      methods: methods.isEmpty ? const ['email'] : methods,
      mode: isMagicLink ? 'magic_link' : 'code',
      pairingNumber: pairingNumber,
      pending: json['pending'] == true,
    );
  }
}

final class StoreCredentialSaved extends StoreCredentialSaveResult {
  const StoreCredentialSaved();
}

final class StoreTwoFactorRequired extends StoreCredentialSaveResult {
  const StoreTwoFactorRequired({
    required this.state,
    required this.methods,
    this.mode = 'code',
    this.pairingNumber,
    this.pending = false,
  });

  final String state;
  final List<String> methods;
  final String mode;
  final int? pairingNumber;
  final bool pending;
}
