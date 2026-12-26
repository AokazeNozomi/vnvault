import 'runner.dart';
import 'store_account.dart';

/// Single declarative capability table for the 7 bundled store extensions.
final class BundledStorePolicy {
  const BundledStorePolicy({
    required this.id,
    this.supportsStoreAccount = false,
    this.supportsLiveDownload = false,
    this.allowsUnratedCatalog = false,
    this.allowsEmptyDuplicatePages = false,
    this.allowsEmptyFilteredPages = false,
    this.canListUploads = false,
    this.requiresSteamDepot = false,
  });

  final String id;
  final bool supportsStoreAccount;
  final bool supportsLiveDownload;
  final bool allowsUnratedCatalog;
  final bool allowsEmptyDuplicatePages;
  final bool allowsEmptyFilteredPages;
  final bool canListUploads;
  final bool requiresSteamDepot;

  static const all = <String, BundledStorePolicy>{
    'store-itch': BundledStorePolicy(
      id: 'store-itch',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsUnratedCatalog: true,
      allowsEmptyDuplicatePages: true,
      canListUploads: true,
    ),
    'store-gog': BundledStorePolicy(
      id: 'store-gog',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsUnratedCatalog: true,
      allowsEmptyFilteredPages: true,
    ),
    'store-jast': BundledStorePolicy(
      id: 'store-jast',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsEmptyFilteredPages: true,
    ),
    'store-dlsite': BundledStorePolicy(
      id: 'store-dlsite',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsEmptyFilteredPages: true,
    ),
    'store-mangagamer': BundledStorePolicy(
      id: 'store-mangagamer',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
    ),
    'store-denpasoft': BundledStorePolicy(
      id: 'store-denpasoft',
      supportsStoreAccount: true,
      supportsLiveDownload: true,
    ),
    'store-steam': BundledStorePolicy(
      id: 'store-steam',
      allowsUnratedCatalog: true,
      allowsEmptyDuplicatePages: true,
      allowsEmptyFilteredPages: true,
      requiresSteamDepot: true,
    ),
  };

  static BundledStorePolicy? of(Json data) =>
      data['repository'] == 'bundled' && data['kind'] == 'store'
      ? all[data['id']]
      : null;

  static bool isLinkedStoreId(Object? id) =>
      all[id]?.supportsStoreAccount ?? false;

  /// Computes `canMirror` honestly:
  /// - Linked `StoreAccount` stores with non-empty `purchases` allow mirroring
  ///   only when at least one approved purchase passes [standardOnly].
  /// - Live-session stores (valid token or cookie, no static override) allow
  ///   mirroring when [supportsLiveDownload] is true.
  /// - Steam allows mirroring only when [hasSteamDepot] and
  ///   [hasSteamUsername] are both true.
  bool canMirrorFor({
    required bool standardOnly,
    required bool hasSteamDepot,
    bool hasSteamUsername = false,
    StoreAccount? account,
  }) {
    if (requiresSteamDepot) return hasSteamDepot && hasSteamUsername;
    if (account == null) return false;
    if (account.purchases.isNotEmpty) {
      return account.purchases.values.any(
        (row) => !standardOnly || row['isAdult'] == false,
      );
    }
    return account.hasSession && supportsLiveDownload;
  }

  bool canListUploadsFor(Json data, StoreAccount account) =>
      canListUploads && account.token != null && data['version'] != '1.0.0';
}
