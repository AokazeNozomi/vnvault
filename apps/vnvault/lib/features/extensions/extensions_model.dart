/// Extension catalog, repository, and store account models.
library;

import '../../core/json.dart';

class StoreAccountEntry {
  const StoreAccountEntry({
    required this.id,
    required this.label,
    required this.configured,
    required this.credentialInvalid,
    required this.canMirror,
    required this.canListUploads,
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
    accountHint: json['accountHint'] is String
        ? json['accountHint'] as String
        : null,
    steamOs: json['steamOs'] is String ? json['steamOs'] as String : null,
    steamUsername: json['steamUsername'] is String
        ? json['steamUsername'] as String
        : null,
    privateAppIds: json.stringifiedList('privateAppIds'),
  );

  final String id;
  final String label;
  final bool configured;
  final bool credentialInvalid;
  final bool? canMirror;
  final bool canListUploads;
  final String? accountHint;
  final String? steamOs;
  final String? steamUsername;
  final List<String> privateAppIds;

  String get displayName => label.isNotEmpty ? label : id;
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
  bool get isJsonMetadataExport =>
      isBundled && authHost == null && id == 'metadata-erogamescape';
  bool get isJsonPurchaseExport =>
      isBundled && kind == 'store' && authHost == null;
}

class RepositorySourceInfo {
  const RepositorySourceInfo({
    required this.url,
    required this.source,
    this.hosts = const [],
    this.removable = false,
  });

  factory RepositorySourceInfo.fromJson(Json json) => RepositorySourceInfo(
    url: json.field('url'),
    source: json.field('source', 'env'),
    hosts: json.stringifiedList('hosts'),
    removable: json['removable'] == true,
  );

  final String url;
  final String source;
  final List<String> hosts;
  final bool removable;
}

class RepositoryPreview {
  const RepositoryPreview({
    required this.url,
    required this.alreadyConfigured,
    required this.extensions,
    required this.declaredHosts,
    required this.newHosts,
  });

  factory RepositoryPreview.fromJson(Json json) => RepositoryPreview(
    url: json.field('url'),
    alreadyConfigured: json['alreadyConfigured'] == true,
    extensions: json
        .rows('extensions')
        .map(RepositoryExtension.fromJson)
        .toList(),
    declaredHosts: json.stringifiedList('declaredHosts'),
    newHosts: json.stringifiedList('newHosts'),
  );

  final String url;
  final bool alreadyConfigured;
  final List<RepositoryExtension> extensions;
  final List<String> declaredHosts;
  final List<String> newHosts;
}

class ExtensionCatalog {
  const ExtensionCatalog({
    required this.repositories,
    required this.extensions,
    this.repositoryDetails = const [],
    this.allowedHosts = const [],
  });

  factory ExtensionCatalog.fromJson(Json json) {
    final repos = json.stringList('repositories', fallback: const ['bundled']);
    final rawDetails = json.rows('repositoryDetails');
    final details = rawDetails.isNotEmpty
        ? rawDetails.map(RepositorySourceInfo.fromJson).toList()
        : [
            for (final url in repos)
              RepositorySourceInfo(
                url: url,
                source: url == 'bundled' ? 'bundled' : 'env',
              ),
          ];
    return ExtensionCatalog(
      repositories: repos,
      extensions: json
          .rows('extensions')
          .map(InstalledExtension.fromJson)
          .toList(),
      repositoryDetails: details,
      allowedHosts: json.stringifiedList('allowedHosts'),
    );
  }

  final List<String> repositories;
  final List<InstalledExtension> extensions;
  final List<RepositorySourceInfo> repositoryDetails;
  final List<String> allowedHosts;

  RepositorySourceInfo? detailFor(String url) =>
      repositoryDetails.where((entry) => entry.url == url).firstOrNull;
}

class RepositoryExtension {
  const RepositoryExtension({
    required this.id,
    required this.name,
    required this.kind,
    required this.version,
    required this.sha256,
    required this.approval,
    required this.hosts,
    this.authHost,
  });

  factory RepositoryExtension.fromJson(Json json) {
    final id = json.field('id');
    final rawKind = json['kind'];
    final kind = rawKind == 'store' || rawKind == 'metadata'
        ? rawKind as String
        : id.startsWith('store-')
        ? 'store'
        : 'metadata';
    return RepositoryExtension(
      id: id,
      name: json.field('name'),
      kind: kind,
      version: json.field('version'),
      sha256: json.field('sha256'),
      approval: json.field('approval'),
      authHost: json['authHost'] is String ? json['authHost'] as String : null,
      hosts: json.stringifiedList('hosts'),
    );
  }

  final String id;
  final String name;
  final String kind;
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
