/// Extension catalog and repository models.
library;

import '../../core/extension_models.dart';
import '../../core/json.dart';

class ExtensionCatalog {
  const ExtensionCatalog({
    required this.repositories,
    required this.extensions,
  });

  factory ExtensionCatalog.fromJson(Json json) => ExtensionCatalog(
    repositories: json.stringList('repositories', fallback: const ['bundled']),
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
    hosts: json.stringifiedList('hosts'),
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
