import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/json.dart';
import '../../core/session_providers.dart';
import '../connections/connection_controller.dart';
import '../stores/stores_controller.dart';
import '../stores/stores_model.dart';
import 'extensions_model.dart';

part 'extensions_controller.g.dart';

@riverpod
Future<ExtensionCatalog> extensionCatalog(Ref ref) async {
  final hasServer = ref.watch(hasServerConnectionProvider);
  final isAdmin = ref.watch(isAdminProvider);
  if (!hasServer || !isAdmin) {
    return const ExtensionCatalog(repositories: [], extensions: []);
  }
  final connection = ref.watch(connectionProvider);
  if (!connection.online) {
    return const ExtensionCatalog(repositories: [], extensions: []);
  }
  final raw = await connection.track(
    () => connection.client.extension.catalog(),
  );
  return ExtensionCatalog.fromJson(decodeJsonObject(raw));
}

@riverpod
Future<RepositoryCatalog> extensionRepository(Ref ref, String url) async {
  final hasServer = ref.watch(hasServerConnectionProvider);
  final isAdmin = ref.watch(isAdminProvider);
  if (!hasServer || !isAdmin) {
    return const RepositoryCatalog(extensions: []);
  }
  final connection = ref.watch(connectionProvider);
  if (!connection.online) {
    return const RepositoryCatalog(extensions: []);
  }
  final raw = await connection.track(
    () => connection.client.extension.repository(url),
  );
  return RepositoryCatalog.fromJson(decodeJsonObject(raw));
}

@riverpod
Map<String, RepositoryExtension> extensionUpdates(Ref ref) {
  final catalog = ref.watch(extensionCatalogProvider).asData?.value;
  if (catalog == null || catalog.extensions.isEmpty) return const {};
  final allowedRepos = catalog.repositories.toSet();
  final reposToCheck = {
    for (final ext in catalog.extensions)
      if (allowedRepos.contains(ext.repository)) ext.repository,
  };
  final byRepo = <String, Map<String, RepositoryExtension>>{};
  for (final repoUrl in reposToCheck) {
    final repoCatalog = ref
        .watch(extensionRepositoryProvider(repoUrl))
        .asData
        ?.value;
    if (repoCatalog == null) continue;
    byRepo[repoUrl] = {for (final item in repoCatalog.extensions) item.id: item};
  }
  final updates = <String, RepositoryExtension>{};
  for (final installed in catalog.extensions) {
    final candidate = byRepo[installed.repository]?[installed.id];
    if (candidate != null &&
        candidate.approval.isNotEmpty &&
        installed.approval.isNotEmpty &&
        candidate.approval != installed.approval) {
      updates[installed.id] = candidate;
    }
  }
  return updates;
}

@Riverpod(keepAlive: true)
class ExtensionsController extends _$ExtensionsController {
  @override
  void build() {}

  void _refreshCatalogAndStores({String? storeId}) {
    if (!ref.mounted) return;
    ref.invalidate(extensionCatalogProvider);
    if (ref.read(storesControllerProvider.exists)) {
      final stores = ref.read(storesControllerProvider.notifier);
      if (storeId != null && storeId.isNotEmpty) {
        stores.invalidateStore(storeId);
      }
      unawaited(stores.loadStores());
    }
  }

  Future<void> configure(InstalledExtension item, String action) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          'configureApproved',
          jsonEncode({
            'id': item.id,
            'action': action,
            'expectedApproval': item.approval,
            'expectedRevision': item.revision,
          }),
        ),
      );
    } finally {
      _refreshCatalogAndStores(storeId: item.id);
    }
  }

  Future<void> install({
    required String url,
    required RepositoryExtension item,
    required InstalledExtension? existing,
  }) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          'installApproved',
          jsonEncode({
            'url': url,
            'id': item.id,
            'expectedDigest': item.sha256,
            'expectedApproval': item.approval,
            'expectedRevision': existing?.revision,
          }),
        ),
      );
    } finally {
      if (ref.mounted) {
        ref.invalidate(extensionRepositoryProvider(url));
        _refreshCatalogAndStores(storeId: item.id);
      }
    }
  }

  Future<StoreCredentialSaveResult> setCredential(
    InstalledExtension item,
    String credential, {
    String account = defaultStoreAccountId,
    String? label,
  }) async {
    final connection = ref.read(connectionProvider);
    var shouldInvalidate = true;
    try {
      final raw = await connection.track(
        () => connection.client.admin.execute(
          'credentialApproved',
          jsonEncode({
            'id': item.id,
            'credential': credential,
            'expectedApproval': item.approval,
            'expectedRevision': item.revision,
            if (account != defaultStoreAccountId) 'account': account,
            if (label != null && label.isNotEmpty) 'label': label,
          }),
        ),
      );
      final result = StoreCredentialSaveResult.fromJson(decodeJsonObject(raw));
      // Keep active extension & store catalogs untouched while a 2FA or
      // magic-link challenge is still pending.
      shouldInvalidate = result is StoreCredentialSaved;
      return result;
    } finally {
      if (shouldInvalidate) _refreshCatalogAndStores(storeId: item.id);
    }
  }

  Future<StoreOAuthStart> startStoreOAuth(String id) async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute(
        'startStoreOAuth',
        jsonEncode({'id': id}),
      ),
    );
    return StoreOAuthStart.fromJson(decodeJsonObject(raw));
  }

  Future<RepositoryPreview> previewRepository(String url) async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute(
        'previewRepository',
        jsonEncode({'url': url.trim()}),
      ),
    );
    return RepositoryPreview.fromJson(decodeJsonObject(raw));
  }

  Future<void> addRepository({
    required String url,
    required List<String> hosts,
  }) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          'addRepository',
          jsonEncode({'url': url.trim(), 'hosts': hosts}),
        ),
      );
    } finally {
      if (ref.mounted) {
        ref.invalidate(extensionCatalogProvider);
        ref.invalidate(extensionRepositoryProvider(url.trim()));
      }
    }
  }

  Future<void> removeRepository(String url) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          'removeRepository',
          jsonEncode({'url': url}),
        ),
      );
    } finally {
      if (ref.mounted) {
        ref.invalidate(extensionCatalogProvider);
        ref.invalidate(extensionRepositoryProvider(url));
      }
    }
  }
}
