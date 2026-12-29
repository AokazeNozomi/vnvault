import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/validation.dart' show defaultStoreAccountId;

import '../../core/session_providers.dart';
import '../../core/shelf_entry.dart';
import '../connections/connection_controller.dart';
import 'stores_model.dart';

part 'stores_controller.g.dart';

const _maxCatalogPages = 20;
final _numericSteamAppId = RegExp(r'^[1-9][0-9]{0,14}$');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

String? _storeCoverUrl(
  Uri webOrigin,
  LinkedStore store,
  String accountId,
  String productId,
  Map<String, dynamic> row,
) {
  if (store.isSteam && _numericSteamAppId.hasMatch(productId)) {
    return webOrigin
        .resolve('api/v1/artwork/steam/$productId/capsule')
        .toString();
  }
  final hasCover =
      row['coverUrl'] is String && (row['coverUrl'] as String).trim().isNotEmpty;
  if (!hasCover && store.id != 'store-dlsite') return null;
  if (productId.trim().isEmpty ||
      productId.length > 256 ||
      productId == '.' ||
      productId.contains('..') ||
      productId.contains('/') ||
      productId.contains(r'\') ||
      _controlChars.hasMatch(productId)) {
    return null;
  }
  final base = webOrigin.resolve('api/v1/artwork/store/');
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      store.id,
      accountId,
      productId,
    ],
  ).toString();
}

Map<String, dynamic> _decodeObject(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Expected JSON object');
  }
  return decoded;
}

@Riverpod(keepAlive: true)
class StoresController extends _$StoresController {
  int _generation = 0;

  @override
  StoresState build() {
    _generation++;
    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    if (!hasServer || !isAdmin) return const StoresState();
    final connection = ref.watch(connectionProvider);
    if (!connection.online) return const StoresState();
    Timer.run(() {
      if (ref.mounted) unawaited(loadStores());
    });
    return const StoresState(loadingStores: true);
  }

  void invalidateStore(String storeId) {
    if (!ref.mounted || !state.catalogs.containsKey(storeId)) return;
    final next = Map<String, StoreCatalogSlice>.of(state.catalogs)
      ..remove(storeId);
    state = state.copyWith(catalogs: next);
  }

  Future<void> loadStores() async {
    if (!ref.mounted) return;
    final hasServer = ref.read(hasServerConnectionProvider);
    final isAdmin = ref.read(isAdminProvider);
    if (!hasServer || !isAdmin) return;
    final connection = ref.read(connectionProvider);
    if (!connection.online) return;
    final gen = _generation;
    state = state.copyWith(loadingStores: true, clearError: true);
    try {
      final raw = await connection.track(
        () => connection.client.extension.catalog(),
      );
      if (!ref.mounted || gen != _generation) return;
      final json = _decodeObject(raw);
      final extensions = json['extensions'];
      final linked = extensions is List
          ? extensions
                .whereType<Map<String, dynamic>>()
                .where(
                  (row) =>
                      row['kind'] == 'store' &&
                      row['enabled'] == true &&
                      row['configured'] == true,
                )
                .map(LinkedStore.fromExtensionJson)
                .where((store) => store.id.isNotEmpty)
                .toList(growable: false)
          : const <LinkedStore>[];
      final previousById = {for (final s in state.stores) s.id: s};
      final linkedById = {for (final s in linked) s.id: s};
      final nextCatalogs = <String, StoreCatalogSlice>{};
      for (final entry in state.catalogs.entries) {
        final nextStore = linkedById[entry.key];
        if (nextStore == null) continue;
        final prevStore = previousById[entry.key];
        if (prevStore != null &&
            !setEquals(
              prevStore.effectiveAccounts.map((a) => a.id).toSet(),
              nextStore.effectiveAccounts.map((a) => a.id).toSet(),
            )) {
          continue;
        }
        nextCatalogs[entry.key] = entry.value;
      }
      state = state.copyWith(
        stores: linked,
        catalogs: nextCatalogs,
        loadingStores: false,
        clearError: true,
      );
    } on Object {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loadingStores: false, error: 'stores_load_failed');
    }
  }

  LinkedStore? _findStore(String storeId) =>
      state.stores.where((store) => store.id == storeId).firstOrNull;

  void _updateSlice(String storeId, StoreCatalogSlice slice) {
    final next = Map<String, StoreCatalogSlice>.of(state.catalogs);
    next[storeId] = slice;
    state = state.copyWith(catalogs: next);
  }

  /// Ensures a store's cached catalog and hidden items are loaded. Automatically
  /// runs a live sync only when the store has never been synced before.
  Future<void> selectStore(String storeId) async {
    final current = state.catalogFor(storeId);
    if (current.loading || current.syncing) return;
    if (current.hasSynced) return;
    await refresh(storeId, sync: false);
    if (!ref.mounted) return;
    final afterCache = state.catalogFor(storeId);
    if (afterCache.error == null &&
        afterCache.syncedAt.isEmpty &&
        afterCache.items.isEmpty) {
      await refresh(storeId, sync: true);
    }
  }

  /// Loads cached catalog entries (when `sync == false`) or triggers a live
  /// store refresh (`sync == true`) across configured accounts (or a single
  /// [account]).
  Future<void> refresh(
    String storeId, {
    bool sync = false,
    String? account,
  }) async {
    if (!ref.mounted) return;
    final hasServer = ref.read(hasServerConnectionProvider);
    final isAdmin = ref.read(isAdminProvider);
    if (!hasServer || !isAdmin) return;
    final connection = ref.read(connectionProvider);
    if (!connection.online) return;
    final store = _findStore(storeId);
    if (store == null) return;
    final gen = _generation;
    final previous = state.catalogFor(storeId);
    _updateSlice(
      storeId,
      previous.copyWith(
        loading: !sync && previous.items.isEmpty,
        syncing: sync,
        clearError: true,
      ),
    );
    try {
      final accounts = account != null && account.isNotEmpty
          ? [
              store.effectiveAccounts.firstWhere(
                (a) => a.id == account,
                orElse: () => StoreAccountInfo(
                  id: account,
                  label: account,
                  configured: true,
                ),
              ),
            ]
          : store.effectiveAccounts;

      final fetchedItems = <StoreShelfEntry>[];
      var latestSyncedAt = previous.syncedAt;
      final hiddenKeys = Set<String>.of(previous.hiddenKeys);

      await connection.track(() async {
        // Refresh hidden items first so the UI reflects server state accurately.
        final hiddenRaw = await connection.client.admin.execute(
          'listHiddenStoreItems',
          jsonEncode({
            'store': storeId,
            if (account != null && account.isNotEmpty) 'account': account,
          }),
        );
        final hiddenJson = _decodeObject(hiddenRaw);
        if (account != null && account.isNotEmpty) {
          hiddenKeys.removeWhere((key) => key.startsWith('$account:'));
        } else {
          hiddenKeys.clear();
        }
        final hiddenRows = hiddenJson['items'];
        if (hiddenRows is List) {
          for (final row in hiddenRows.whereType<Map<String, dynamic>>()) {
            final acc = row['account'] is String
                ? row['account'] as String
                : defaultStoreAccountId;
            final prod = row['productId'] is String
                ? row['productId'] as String
                : '';
            if (prod.isNotEmpty) {
              hiddenKeys.add(StoreCatalogSlice.hiddenKey(acc, prod));
            }
          }
        }

        for (final acc in accounts) {
          var page = 1;
          var more = true;
          while (more && page <= _maxCatalogPages && !connection.closed) {
            final raw = await connection.client.extension.invoke(
              storeId,
              sync && page == 1 ? 'refresh' : 'cached',
              jsonEncode({
                'page': page,
                if (acc.id != defaultStoreAccountId) 'account': acc.id,
              }),
            );
            final json = _decodeObject(raw);
            final snapshot = json['snapshot'] is String
                ? json['snapshot'] as String
                : '';
            final syncedAt = json['syncedAt'] is String
                ? json['syncedAt'] as String
                : '';
            if (syncedAt.isNotEmpty) latestSyncedAt = syncedAt;
            final items = json['items'];
            if (items is List) {
              for (final row in items.whereType<Map<String, dynamic>>()) {
                final productId = row['id'] is String
                    ? row['id'] as String
                    : '';
                if (productId.isEmpty) continue;
                final title = row['title'] is String
                    ? row['title'] as String
                    : productId;
                final coverUrl = _storeCoverUrl(
                  connection.webOrigin,
                  store,
                  acc.id,
                  productId,
                  row,
                );
                final hidden = hiddenKeys.contains(
                  StoreCatalogSlice.hiddenKey(acc.id, productId),
                );
                fetchedItems.add(
                  StoreShelfEntry(
                    storeId: storeId,
                    accountId: acc.id,
                    productId: productId,
                    title: title,
                    coverUrl: coverUrl,
                    owned: true,
                    installed: row['installed'] == true,
                    hidden: hidden,
                    snapshot: snapshot,
                    metadata: row,
                  ),
                );
              }
            }
            more = json['more'] == true;
            page++;
          }
        }
      });

      if (!ref.mounted || gen != _generation) return;
      final merged = account != null && account.isNotEmpty
          ? [
              ...previous.items.where((item) => item.accountId != account),
              ...fetchedItems,
            ]
          : fetchedItems;
      final finalItems = [
        for (final item in merged)
          StoreShelfEntry(
            storeId: item.storeId,
            accountId: item.accountId,
            productId: item.productId,
            title: item.title,
            coverUrl: item.coverUrl,
            owned: item.owned,
            installed: item.installed,
            hidden: hiddenKeys.contains(
              StoreCatalogSlice.hiddenKey(item.accountId, item.productId),
            ),
            snapshot: item.snapshot,
            metadata: item.metadata,
          ),
      ];
      _updateSlice(
        storeId,
        StoreCatalogSlice(
          items: finalItems,
          hiddenKeys: hiddenKeys,
          syncedAt: latestSyncedAt,
          loading: false,
          syncing: false,
          hasSynced: true,
        ),
      );
    } on Object {
      if (!ref.mounted || gen != _generation) return;
      _updateSlice(
        storeId,
        previous.copyWith(
          loading: false,
          syncing: false,
          hasSynced: true,
          error: 'store_sync_failed',
        ),
      );
    }
  }

  Future<void> hideStoreItem({
    required String storeId,
    required String accountId,
    required String productId,
  }) => _setHidden(
    storeId: storeId,
    accountId: accountId,
    productId: productId,
    hidden: true,
  );

  Future<void> unhideStoreItem({
    required String storeId,
    required String accountId,
    required String productId,
  }) => _setHidden(
    storeId: storeId,
    accountId: accountId,
    productId: productId,
    hidden: false,
  );

  Future<void> _setHidden({
    required String storeId,
    required String accountId,
    required String productId,
    required bool hidden,
  }) async {
    final connection = ref.read(connectionProvider);
    await connection.track(
      () => connection.client.admin.execute(
        hidden ? 'hideStoreItem' : 'unhideStoreItem',
        jsonEncode({
          'store': storeId,
          'account': accountId,
          'productId': productId,
        }),
      ),
    );
    if (!ref.mounted) return;
    final slice = state.catalogFor(storeId);
    final key = StoreCatalogSlice.hiddenKey(accountId, productId);
    final nextHidden = Set<String>.of(slice.hiddenKeys);
    if (hidden) {
      nextHidden.add(key);
    } else {
      nextHidden.remove(key);
    }
    final nextItems = [
      for (final item in slice.items)
        if (item.accountId == accountId && item.productId == productId)
          StoreShelfEntry(
            storeId: item.storeId,
            accountId: item.accountId,
            productId: item.productId,
            title: item.title,
            coverUrl: item.coverUrl,
            owned: item.owned,
            installed: item.installed,
            hidden: hidden,
            snapshot: item.snapshot,
            metadata: item.metadata,
          )
        else
          item,
    ];
    _updateSlice(
      storeId,
      slice.copyWith(items: nextItems, hiddenKeys: nextHidden),
    );
  }

  Future<int> queueDownloads({
    required String storeId,
    required String snapshot,
    required List<String> productIds,
    String accountId = defaultStoreAccountId,
    Map<String, String> titles = const {},
  }) async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute(
        'queueDownloads',
        jsonEncode({
          'id': storeId,
          'snapshot': snapshot,
          'productIds': productIds,
          if (accountId != defaultStoreAccountId) 'account': accountId,
          if (titles.isNotEmpty) 'titles': titles,
        }),
      ),
    );
    final json = _decodeObject(raw);
    return json['count'] is int ? json['count'] as int : productIds.length;
  }

  Future<void> download({
    required String storeId,
    required String snapshot,
    required String productId,
    String accountId = defaultStoreAccountId,
    String? title,
  }) async {
    final connection = ref.read(connectionProvider);
    final trimmedTitle = title?.trim();
    await connection.track(
      () => connection.client.admin.execute(
        'download',
        jsonEncode({
          'id': storeId,
          'snapshot': snapshot,
          'productId': productId,
          if (accountId != defaultStoreAccountId) 'account': accountId,
          if (trimmedTitle != null && trimmedTitle.isNotEmpty)
            'title': trimmedTitle,
        }),
      ),
    );
  }
}
