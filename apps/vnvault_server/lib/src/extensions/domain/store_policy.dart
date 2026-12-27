import 'manifest.dart';
import 'store_credential.dart';
import 'types.dart';

enum StoreAuthMode {
  oauthCode,
  emailPassword,
  apiKeyOrOAuth,
  steamDepot,
}

/// Single declarative capability table for the 5 bundled store extensions.
final class BundledStorePolicy {
  const BundledStorePolicy({
    required this.id,
    required this.authMode,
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

  static bool supportsAccount(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'store' &&
      (data['authHost'] == null || isLinkedStoreId(data['id']));

  static StoreCredential parseAccount(
    Json data,
    String rawCredential,
    Set<String> allowedHosts,
  ) {
    if (!supportsAccount(data)) {
      throw const FormatException(
        'Invalid store credential or purchase export',
      );
    }
    return StoreCredential.parseAccount(data, rawCredential, allowedHosts);
  }

  /// Ensures older manifests cannot accept newer auth exchanges or exports.
  static bool requiresAccountUpdate(Json data) =>
      data['authHost'] != null &&
      isVersionOlderThan(data['version'] as String?, '1.0.1');

  static bool requiresSteamDepotUpdate(Json data) =>
      isVersionOlderThan(data['version'] as String?, '1.3.0');

  static bool requiresSteamPrivateAppIdsUpdate(Json data) =>
      isVersionOlderThan(data['version'] as String?, '1.4.0');

  /// Computes `canMirror` honestly:
  /// - Linked store accounts with non-empty `purchases` allow mirroring only
  ///   when at least one approved purchase passes [standardOnly].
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
    StoreCredential? credential,
  }) {
    if (requiresSteamDepot) return hasSteamDepot && hasSteamUsername;
    if (credential == null) return false;
    if (credential.purchases.isNotEmpty) {
      return credential.purchases.values.any(
        (row) => !standardOnly || row['isAdult'] == false,
      );
    }
    if (requiresDlsiteWorker) {
      return hasDlsiteWorker && credential is DlsiteLoginCredential;
    }
    return credential.hasSession && supportsLiveDownload;
  }

  bool canListUploadsFor(Json data, StoreCredential credential) =>
      canListUploads &&
      (credential is ApiTokenCredential ||
          credential is ItchOAuthCredential) &&
      !isVersionOlderThan(data['version'] as String?, '1.0.1');
}
