import 'runner.dart';
import 'store_account.dart';
import 'store_credential.dart';

/// Single declarative capability table for the 5 bundled store extensions.
final class BundledStorePolicy {
  const BundledStorePolicy({
    required this.id,
    this.authMode = StoreAuthMode.rawToken,
    this.supportsStoreAccount = false,
    this.supportsLiveDownload = false,
    this.allowsUnratedCatalog = false,
    this.allowsEmptyDuplicatePages = false,
    this.allowsEmptyFilteredPages = false,
    this.canListUploads = false,
    this.requiresSteamDepot = false,
    this.requiresDlsiteWorker = false,
  });

  final String id;
  final StoreAuthMode authMode;
  final bool supportsStoreAccount;
  final bool supportsLiveDownload;
  final bool allowsUnratedCatalog;
  final bool allowsEmptyDuplicatePages;
  final bool allowsEmptyFilteredPages;
  final bool canListUploads;
  final bool requiresSteamDepot;
  final bool requiresDlsiteWorker;

  static const all = <String, BundledStorePolicy>{
    'store-itch': BundledStorePolicy(
      id: 'store-itch',
      authMode: StoreAuthMode.apiKeyOrOAuth,
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsUnratedCatalog: true,
      allowsEmptyDuplicatePages: true,
      canListUploads: true,
    ),
    'store-gog': BundledStorePolicy(
      id: 'store-gog',
      authMode: StoreAuthMode.oauthCode,
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsUnratedCatalog: true,
      allowsEmptyFilteredPages: true,
    ),
    'store-jast': BundledStorePolicy(
      id: 'store-jast',
      authMode: StoreAuthMode.emailPassword,
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsEmptyFilteredPages: true,
    ),
    'store-dlsite': BundledStorePolicy(
      id: 'store-dlsite',
      authMode: StoreAuthMode.emailPassword,
      supportsStoreAccount: true,
      supportsLiveDownload: true,
      allowsEmptyFilteredPages: true,
      requiresDlsiteWorker: true,
    ),
    'store-steam': BundledStorePolicy(
      id: 'store-steam',
      authMode: StoreAuthMode.steamDepot,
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
  /// - DLsite live login allows mirroring only when [hasDlsiteWorker] is true.
  /// - Other live-session stores allow mirroring when [supportsLiveDownload] is
  ///   true.
  /// - Steam allows mirroring only when [hasSteamDepot] and
  ///   [hasSteamUsername] are both true.
  bool canMirrorFor({
    required bool standardOnly,
    required bool hasSteamDepot,
    bool hasSteamUsername = false,
    bool hasDlsiteWorker = false,
    StoreAccount? account,
  }) {
    if (requiresSteamDepot) return hasSteamDepot && hasSteamUsername;
    if (account == null) return false;
    if (account.purchases.isNotEmpty) {
      return account.purchases.values.any(
        (row) => !standardOnly || row['isAdult'] == false,
      );
    }
    if (requiresDlsiteWorker) {
      return hasDlsiteWorker && account.credential is DlsiteLoginCredential;
    }
    return account.hasSession && supportsLiveDownload;
  }

  bool canListUploadsFor(Json data, StoreAccount account) =>
      canListUploads &&
      (account.credential is ApiTokenCredential ||
          account.credential is ItchOAuthCredential) &&
      data['version'] != '1.0.0';
}
