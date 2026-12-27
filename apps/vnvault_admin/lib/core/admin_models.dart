/// Pure, framework-independent models for the VNVault administration console.
library;

typedef Json = Map<String, dynamic>;

extension JsonFields on Json {
  List<Json> rows(String name) => (this[name] as List<dynamic>? ?? const [])
      .whereType<Json>()
      .toList(growable: false);

  String field(String name, [String fallback = '']) =>
      this[name]?.toString() ?? fallback;
}

enum Operation {
  overview,
  installApproved,
  credentialApproved,
  configureApproved,
  startStoreOAuth,
  previewCover,
  saveCover,
  removeCover,
  rescan,
  match,
  override,
  import,
  patches,
  compose,
  detach,
  stop,
  download,
  queueDownloads,
  cancelDownload,
  retryDownload,
  inbox,
  verifyStaged,
  removeStaged,
  promoteStaged,
}

enum Permission {
  read('library.read'),
  download('library.download'),
  saves('saves.write'),
  sessions('sessions.control'),
  admin('admin'),
  host('host.agent');

  const Permission(this.scope);
  final String scope;
}

class AuthStatus {
  const AuthStatus({
    required this.mode,
    required this.authenticated,
    required this.admin,
    required this.setupRequired,
    required this.autoLogin,
    this.user,
  });

  factory AuthStatus.fromJson(Json json) => AuthStatus(
    mode: json.field('mode'),
    authenticated: json['authenticated'] == true,
    admin: json['admin'] == true,
    setupRequired: json['setupRequired'] == true,
    autoLogin: json['autoLogin'] == true,
    user: json['user'] is String ? json['user'] as String : null,
  );

  final String mode;
  final bool authenticated;
  final bool admin;
  final bool setupRequired;
  final bool autoLogin;
  final String? user;

  bool get authorized => authenticated && admin;
}

class LogoutResult {
  const LogoutResult({this.redirect});

  factory LogoutResult.fromJson(Json json) => LogoutResult(
    redirect: json['redirect'] is String ? json['redirect'] as String : null,
  );

  final String? redirect;
}

class StorageInfo {
  const StorageInfo({this.bytes, this.freeBytes});

  factory StorageInfo.fromJson(Json json) => StorageInfo(
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    freeBytes: json['freeBytes'] is num ? json['freeBytes'] as num : null,
  );

  final num? bytes;
  final num? freeBytes;
}

class StreamingHost {
  const StreamingHost({
    required this.id,
    required this.name,
    required this.status,
  });

  factory StreamingHost.fromJson(Json json) => StreamingHost(
    id: json.field('id'),
    name: json.field('name', json.field('id')),
    status: json.field('status'),
  );

  final String id;
  final String name;
  final String status;
}

class ActiveSession {
  const ActiveSession({
    required this.id,
    required this.title,
    required this.state,
    required this.generation,
  });

  factory ActiveSession.fromJson(Json json) => ActiveSession(
    id: json.field('id'),
    title: json.field('title', json.field('id')),
    state: json.field('state'),
    generation: json['generation'],
  );

  final String id;
  final String title;
  final String state;
  final Object? generation;
}

class AdminJob {
  const AdminJob({
    required this.id,
    required this.label,
    required this.state,
    required this.submittedAt,
    required this.finishedAt,
    this.bytes,
    this.sha256,
    this.reason,
    this.canCancel = false,
    this.canRetry = false,
  });

  factory AdminJob.fromJson(Json json) => AdminJob(
    id: json.field('id'),
    label: json.field('label', json.field('id')),
    state: json.field('state'),
    submittedAt: json.field('submittedAt'),
    finishedAt: json.field('finishedAt'),
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    sha256: json['sha256'] is String ? json['sha256'] as String : null,
    reason: json['reason'] is String ? json['reason'] as String : null,
    canCancel: json['canCancel'] == true,
    canRetry: json['canRetry'] == true,
  );

  final String id;
  final String label;
  final String state;
  final String submittedAt;
  final String finishedAt;
  final num? bytes;
  final String? sha256;
  final String? reason;
  final bool canCancel;
  final bool canRetry;

  Object get identity => id.isNotEmpty ? id : (label, state, submittedAt);
}

class AdminOverview {
  const AdminOverview({
    required this.storage,
    required this.hosts,
    required this.sessions,
    required this.jobs,
    required this.storeCount,
  });

  factory AdminOverview.fromJson(Json json) => AdminOverview(
    storage: StorageInfo.fromJson(json['storage'] as Json? ?? const {}),
    hosts: json.rows('hosts').map(StreamingHost.fromJson).toList(),
    sessions: json.rows('sessions').map(ActiveSession.fromJson).toList(),
    jobs: json.rows('jobs').map(AdminJob.fromJson).toList(),
    storeCount: json.rows('stores').length,
  );

  final StorageInfo storage;
  final List<StreamingHost> hosts;
  final List<ActiveSession> sessions;
  final List<AdminJob> jobs;
  final int storeCount;
}

class ReviewedCover {
  const ReviewedCover({
    required this.game,
    required this.index,
    required this.version,
  });

  factory ReviewedCover.fromJson(Json json) => ReviewedCover(
    game: json.field('game'),
    index: json['index'] is int ? json['index'] as int : 0,
    version: json.field('version'),
  );

  final String game;
  final int index;
  final String version;
}

class TitleDetails {
  const TitleDetails({
    required this.vndbId,
    required this.title,
    required this.original,
    required this.developer,
    required this.description,
    this.reviewedCover,
  });

  factory TitleDetails.fromJson(Json payload) {
    final data = payload['metadata'] is Json
        ? payload['metadata'] as Json
        : payload;
    final cover = data['reviewedCover'] is Json
        ? ReviewedCover.fromJson(data['reviewedCover'] as Json)
        : null;
    return TitleDetails(
      vndbId: data.field('id'),
      title: data.field('title'),
      original: data.field('original'),
      developer: data.field('developer'),
      description: data.field('description'),
      reviewedCover: cover,
    );
  }

  final String vndbId;
  final String title;
  final String original;
  final String developer;
  final String description;
  final ReviewedCover? reviewedCover;

  List<String> get visibleFields => [
    for (final value in [title, original, developer, description])
      if (value.isNotEmpty) value,
  ];
}

class CoverPreview {
  const CoverPreview({
    required this.game,
    required this.index,
    required this.count,
    required this.available,
    required this.digest,
    required this.bytesBase64,
    required this.standardOnly,
    required this.hasVersion,
    this.version,
  });

  factory CoverPreview.fromJson(Json json) => CoverPreview(
    game: json.field('game'),
    index: json['index'] as int,
    count: json['count'] as int,
    available: json['available'] != false,
    digest: json.field('digest'),
    bytesBase64: json['bytes'] is String ? json['bytes'] as String : '',
    standardOnly: json['standardOnly'] != false,
    hasVersion: json.containsKey('version'),
    version: json['version'] is String ? json['version'] as String : null,
  );

  final String game;
  final int index;
  final int count;
  final bool available;
  final String digest;
  final String bytesBase64;
  final bool standardOnly;
  final bool hasVersion;
  final String? version;
}

class MetadataSearchItem {
  const MetadataSearchItem({
    required this.id,
    required this.title,
    this.released,
  });

  factory MetadataSearchItem.fromJson(Json json) => MetadataSearchItem(
    id: json.field('id'),
    title: json.field('title'),
    released: json['released']?.toString(),
  );

  final String id;
  final String title;
  final String? released;
}

class MetadataSearchResult {
  const MetadataSearchResult({required this.items, required this.more});

  factory MetadataSearchResult.fromJson(Json json) => MetadataSearchResult(
    items: json.rows('items').map(MetadataSearchItem.fromJson).toList(),
    more: json['more'] == true,
  );

  final List<MetadataSearchItem> items;
  final bool more;
}

class MetadataRecordDetails {
  const MetadataRecordDetails({
    required this.id,
    required this.title,
    required this.available,
    this.original,
    this.released,
    this.rating,
    this.votes,
    this.description,
    this.developers = const [],
    this.artworkCount,
  });

  factory MetadataRecordDetails.fromJson(Json json) => MetadataRecordDetails(
    id: json.field('id'),
    title: json.field('title'),
    available: json['available'] != false,
    original: json['original']?.toString(),
    released: json['released']?.toString(),
    rating: json['rating']?.toString(),
    votes: json['votes']?.toString(),
    description: json['description']?.toString(),
    developers: json
        .rows('developers')
        .map((row) => row.field('name'))
        .where((name) => name.isNotEmpty)
        .toList(),
    artworkCount: json['artwork'] != null ? json.rows('artwork').length : null,
  );

  final String id;
  final String title;
  final bool available;
  final String? original;
  final String? released;
  final String? rating;
  final String? votes;
  final String? description;
  final List<String> developers;
  final int? artworkCount;
}

class StoreAccountEntry {
  const StoreAccountEntry({
    required this.id,
    required this.label,
    required this.configured,
    required this.credentialInvalid,
    required this.canMirror,
    required this.canListUploads,
    this.authType,
    this.accountHint,
    this.steamOs,
    this.steamUsername,
    this.privateAppIds = const [],
  });

  factory StoreAccountEntry.fromJson(Json json) => StoreAccountEntry(
    id: json.field('id', 'default'),
    label: json.field('label'),
    configured: json['configured'] == true,
    credentialInvalid: json['credentialInvalid'] == true,
    canMirror: json['canMirror'] is bool ? json['canMirror'] as bool : null,
    canListUploads: json['canListUploads'] == true,
    authType: json['authType'] is String ? json['authType'] as String : null,
    accountHint: json['accountHint'] is String
        ? json['accountHint'] as String
        : null,
    steamOs: json['steamOs'] is String ? json['steamOs'] as String : null,
    steamUsername: json['steamUsername'] is String
        ? json['steamUsername'] as String
        : null,
    privateAppIds: (json['privateAppIds'] as List<dynamic>? ?? const [])
        .map((value) => value.toString())
        .toList(growable: false),
  );

  final String id;
  final String label;
  final bool configured;
  final bool credentialInvalid;
  final bool? canMirror;
  final bool canListUploads;
  final String? authType;
  final String? accountHint;
  final String? steamOs;
  final String? steamUsername;
  final List<String> privateAppIds;

  String get displayName => label.isNotEmpty ? label : id;
}

class StoreOAuthStart {
  const StoreOAuthStart({
    required this.authorizeUrl,
    required this.redirectUri,
    required this.mode,
    this.state,
  });

  factory StoreOAuthStart.fromJson(Json json) => StoreOAuthStart(
    authorizeUrl: json.field('authorizeUrl'),
    redirectUri: json.field('redirectUri'),
    mode: json.field('mode'),
    state: json['state'] is String ? json['state'] as String : null,
  );

  final String authorizeUrl;
  final String redirectUri;
  final String mode;
  final String? state;
}

class InstalledExtension {
  const InstalledExtension({
    required this.id,
    required this.name,
    required this.kind,
    required this.version,
    required this.repository,
    required this.approval,
    required this.revision,
    required this.enabled,
    required this.configured,
    required this.credentialInvalid,
    required this.canListUploads,
    this.authHost,
    this.authMode,
    this.oauthAvailable,
    this.dlsiteWorkerAvailable,
    this.canMirror,
    this.steamDepotAvailable,
    this.accounts = const [],
  });

  factory InstalledExtension.fromJson(Json json) => InstalledExtension(
    id: json.field('id'),
    name: json.field('name'),
    kind: json.field('kind'),
    version: json.field('version'),
    repository: json.field('repository'),
    approval: json.field('approval'),
    revision: json.field('revision'),
    authHost: json['authHost'] is String ? json['authHost'] as String : null,
    authMode: json['authMode'] is String ? json['authMode'] as String : null,
    oauthAvailable: json['oauthAvailable'] is bool
        ? json['oauthAvailable'] as bool
        : null,
    dlsiteWorkerAvailable: json['dlsiteWorkerAvailable'] is bool
        ? json['dlsiteWorkerAvailable'] as bool
        : null,
    enabled: json['enabled'] == true,
    configured: json['configured'] == true,
    credentialInvalid: json['credentialInvalid'] == true,
    canMirror: json['canMirror'] is bool ? json['canMirror'] as bool : null,
    steamDepotAvailable: json['steamDepotAvailable'] is bool
        ? json['steamDepotAvailable'] as bool
        : null,
    canListUploads: json['canListUploads'] == true,
    accounts: json.rows('accounts').map(StoreAccountEntry.fromJson).toList(),
  );

  final String id;
  final String name;
  final String kind;
  final String version;
  final String repository;
  final String approval;
  final String revision;
  final String? authHost;
  final String? authMode;
  final bool? oauthAvailable;
  final bool? dlsiteWorkerAvailable;
  final bool enabled;
  final bool configured;
  final bool credentialInvalid;
  final bool? canMirror;
  final bool? steamDepotAvailable;
  final bool canListUploads;
  final List<StoreAccountEntry> accounts;

  bool get isBundled => repository == 'bundled';
  bool get isCatalogOnly => isBundled && !(canMirror ?? authHost == null);
  bool isAccountCatalogOnly(StoreAccountEntry account) =>
      isBundled && !(account.canMirror ?? authHost == null);
  bool get isLocalMetadataExport =>
      isBundled && authHost == null && id == 'metadata-erogamescape';
  bool get isLocalPurchaseExport =>
      isBundled && kind == 'store' && authHost == null;
  bool get supportsLookup {
    if (!isBundled || !enabled) return false;
    return switch (id) {
      'metadata-vndb' || 'metadata-bangumi' || 'metadata-dlsite' => true,
      'metadata-steamgriddb' || 'metadata-erogamescape' => configured,
      _ => false,
    };
  }
}

class ExtensionCatalog {
  const ExtensionCatalog({
    required this.repositories,
    required this.extensions,
  });

  factory ExtensionCatalog.fromJson(Json json) => ExtensionCatalog(
    repositories: (json['repositories'] as List<dynamic>? ?? const ['bundled'])
        .cast<String>()
        .toList(),
    extensions: json
        .rows('extensions')
        .map(InstalledExtension.fromJson)
        .toList(),
  );

  final List<String> repositories;
  final List<InstalledExtension> extensions;
}

class RepositoryExtension {
  const RepositoryExtension({
    required this.id,
    required this.name,
    required this.version,
    required this.sha256,
    required this.approval,
    required this.hosts,
    this.authHost,
  });

  factory RepositoryExtension.fromJson(Json json) => RepositoryExtension(
    id: json.field('id'),
    name: json.field('name'),
    version: json.field('version'),
    sha256: json.field('sha256'),
    approval: json.field('approval'),
    authHost: json['authHost'] is String ? json['authHost'] as String : null,
    hosts: (json['hosts'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList(),
  );

  final String id;
  final String name;
  final String version;
  final String sha256;
  final String approval;
  final String? authHost;
  final List<String> hosts;
}

class RepositoryCatalog {
  const RepositoryCatalog({required this.extensions});

  factory RepositoryCatalog.fromJson(Json json) => RepositoryCatalog(
    extensions: json
        .rows('extensions')
        .map(RepositoryExtension.fromJson)
        .toList(),
  );

  final List<RepositoryExtension> extensions;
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

class ApiKeyRecord {
  const ApiKeyRecord({
    required this.id,
    required this.name,
    required this.scopes,
    required this.createdAt,
  });

  factory ApiKeyRecord.fromJson(Json json) => ApiKeyRecord(
    id: json.field('id'),
    name: json.field('name'),
    scopes: (json['scopes'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList(),
    createdAt: json.field('createdAt'),
  );

  final String id;
  final String name;
  final List<String> scopes;
  final String createdAt;
}

class ApiKeyList {
  const ApiKeyList({required this.keys});

  factory ApiKeyList.fromJson(Json json) =>
      ApiKeyList(keys: json.rows('keys').map(ApiKeyRecord.fromJson).toList());

  final List<ApiKeyRecord> keys;
}

class CreatedApiKey {
  const CreatedApiKey({required this.id, required this.token});

  factory CreatedApiKey.fromJson(Json json) =>
      CreatedApiKey(id: json.field('id'), token: json['token'] as String);

  final String id;
  final String token;
}

class StagedFile {
  const StagedFile({
    required this.id,
    required this.sha256,
    required this.stamp,
    required this.modified,
    this.bytes,
  });

  factory StagedFile.fromJson(Json json) => StagedFile(
    id: json.field('id'),
    sha256: json.field('sha256'),
    stamp: json.field('stamp'),
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    modified: json.field('modified'),
  );

  final String id;
  final String sha256;
  final String stamp;
  final num? bytes;
  final String modified;

  Json get identityPayload => {'id': id, 'sha256': sha256, 'stamp': stamp};
}

class StoreInbox {
  const StoreInbox({
    required this.configured,
    required this.items,
    required this.count,
    required this.more,
    this.stagedBytes,
    this.freeBytes,
  });

  factory StoreInbox.fromJson(Json json) => StoreInbox(
    configured: json['configured'] == true,
    items: json.rows('items').map(StagedFile.fromJson).toList(),
    count: json.field('count', '0'),
    stagedBytes: json['stagedBytes'] is num ? json['stagedBytes'] as num : null,
    freeBytes: json['freeBytes'] is num ? json['freeBytes'] as num : null,
    more: json['more'] == true,
  );

  final bool configured;
  final List<StagedFile> items;
  final String count;
  final num? stagedBytes;
  final num? freeBytes;
  final bool more;
}

class PromotionRequest {
  const PromotionRequest({
    required this.file,
    required this.patch,
    required this.targetName,
    this.entryId,
  });

  final StagedFile file;
  final bool patch;
  final String targetName;
  final int? entryId;

  Json toPayload() => {
    ...file.identityPayload,
    'destinationKind': patch ? 'patch' : 'game',
    'targetName': targetName,
    if (patch) 'entryId': entryId,
  };
}

class ActionResult {
  const ActionResult({
    this.ok = false,
    this.saved = false,
    this.count,
    this.message,
    this.patches = const [],
  });

  factory ActionResult.fromJson(Json json) => ActionResult(
    ok: json['ok'] == true,
    saved: json['saved'] == true,
    count: json['count'] is int ? json['count'] as int : null,
    message: json['message'] is String ? json['message'] as String : null,
    patches: (json['patches'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList(),
  );

  final bool ok;
  final bool saved;
  final int? count;
  final String? message;
  final List<String> patches;
}
