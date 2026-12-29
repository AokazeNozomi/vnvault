import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'domain/manifest.dart';
import 'domain/steam_credential.dart';
import 'domain/store_credential.dart';
import 'domain/store_policy.dart';
import 'domain/types.dart';
import 'runtime/extension_locks.dart';
import 'runtime/provider_transport.dart';
import 'runtime/quickjs_worker.dart';
import 'storage/account_registry.dart';
import 'storage/repository_registry.dart';
import 'storage/secret_store.dart';
import 'storage/store_catalog_cache.dart';
import 'stores/dlsite_worker.dart';
import 'stores/steam_depot.dart';
import 'stores/store_auth_client.dart';
import 'stores/store_download_resolver.dart' as downloads;
import 'stores/store_session_manager.dart';
import 'stores/store_sync_runner.dart';

/// The administrator approves exact repository URLs independently of content
/// hashes. External packages additionally need host approval for each origin.
class Extensions {
  Extensions({
    required this.root,
    required this.bundled,
    required this.worker,
    this.repositories = const {},
    this.allowedHosts = const {},
    this.standardOnly = true,
    this.secretKey,
    this.steamDepot,
    this.dlsiteWorker,
    StoreAuthClient? storeAuth,
    ProviderTransport? transport,
  }) : _transport = transport ?? ProviderTransport(),
       _storeAuth = storeAuth ?? StoreAuthClient(transport: transport),
       _secrets = ExtensionSecretStore(root: root, secretKey: secretKey) {
    _sessions = StoreSessionManager(
      secrets: _secrets,
      storeAuth: _storeAuth,
      dlsiteWorker: dlsiteWorker,
    );
    _catalogCache = StoreCatalogCache(
      secrets: _secrets,
      standardOnly: standardOnly,
    );
    _syncRunner = StoreSyncRunner(
      hasSecretKey: () => secretKey != null,
      catalog: catalog,
      refresh: (id, accountId) =>
          invoke(id, 'refresh', {}, accountId: accountId),
    );
  }

  static final instance = Extensions.fromEnvironment(Platform.environment);

  factory Extensions.fromEnvironment(Map<String, String> env) {
    Set<String> list(String key, {bool lowercase = false}) => (env[key] ?? '')
        .split(',')
        .map((entry) => lowercase ? entry.trim().toLowerCase() : entry.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final encoding = env['EXTENSION_SECRET_KEY'];
    SecretKey? key;
    if (encoding != null && encoding.isNotEmpty) {
      // Base64 decoder errors include their source. Never let those reach
      // startup logs, and reject noncanonical or wrong-length values.
      try {
        final bytes = base64Decode(encoding);
        if (bytes.length != 32 || base64Encode(bytes) != encoding) {
          throw const FormatException();
        }
        key = SecretKey(bytes);
      } on FormatException {
        throw const FormatException('Invalid EXTENSION_SECRET_KEY');
      }
    }
    final repositories = list('EXTENSION_REPOSITORIES');
    for (final url in repositories) {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.path.endsWith('/index.json') || uri.hasQuery) {
        throw const FormatException('Invalid extension repository URL');
      }
      validateAllowedHttpsOrigin(uri, {uri.host});
    }
    final transport = ProviderTransport();
    return Extensions(
      root: Directory(env['EXTENSION_ROOT'] ?? 'data/extensions'),
      bundled: Directory(env['EXTENSION_BUNDLED'] ?? '../../extensions'),
      worker: ExtensionWorker(env['EXTENSION_WORKER'] ?? ''),
      repositories: repositories,
      allowedHosts: list('EXTENSION_HOSTS', lowercase: true),
      standardOnly: env['CONTENT_POLICY'] != 'unrestricted',
      secretKey: key,
      steamDepot: SteamDepotDownloader.fromEnvironment(env),
      dlsiteWorker: DlsiteWorker.fromEnvironment(env),
      storeAuth: StoreAuthClient.fromEnvironment(env, transport: transport),
      transport: transport,
    );
  }

  final Directory root, bundled;
  final ExtensionWorker worker;
  final ProviderTransport _transport;
  final StoreAuthClient _storeAuth;
  final ExtensionSecretStore _secrets;
  late final StoreSessionManager _sessions;
  late final StoreAccountRegistry _accounts = StoreAccountRegistry(_secrets);
  late final ExtensionRepositoryRegistry _repoRegistry =
      ExtensionRepositoryRegistry(_secrets);
  late final StoreCatalogCache _catalogCache;
  late final StoreSyncRunner _syncRunner;
  final Set<String> repositories, allowedHosts;

  Future<Set<String>> effectiveRepositories() async => {
    ...repositories,
    for (final record in await _repoRegistry.list()) record.url,
  };

  Future<Set<String>> effectiveAllowedHosts() async => {
    ...allowedHosts,
    for (final record in await _repoRegistry.list()) ...record.hosts,
  };
  final bool standardOnly;
  final SecretKey? secretKey;
  final SteamDepotDownloader? steamDepot;
  final DlsiteWorker? dlsiteWorker;

  Future<Json> startStoreOAuth(String id) async {
    final data = await _load(id);
    if (data['enabled'] != true ||
        data['repository'] != 'bundled' ||
        data['kind'] != 'store') {
      throw StateError('OAuth unavailable for this store');
    }
    return switch (id) {
      'store-gog' => _storeAuth.startGogOAuth(),
      'store-itch' => _storeAuth.startItchOAuth(),
      _ => throw StateError('OAuth unavailable for this store'),
    };
  }

  final _locks = ExtensionLocks();

  Future<String> _fetch(
    String url,
    String relativePath, {
    Set<String>? knownRepositories,
  }) async {
    if (url == 'bundled') {
      final file = File(path.join(bundled.path, relativePath));
      if (await file.length() > 524288) throw StateError('Oversized file');
      return file.readAsString();
    }
    final activeRepos = knownRepositories ?? await effectiveRepositories();
    if (!activeRepos.contains(url)) throw StateError('Repository not trusted');
    final base = Uri.parse(url);
    validateAllowedHttpsOrigin(base, {base.host});
    if (!base.path.endsWith('/index.json') || base.hasQuery) {
      throw const FormatException('Invalid repository');
    }
    final uri = base.resolve(relativePath);
    validateAllowedHttpsOrigin(uri, {base.host});
    return _transport.read(uri, limit: 524288);
  }

  Json _manifest(
    Json row,
    String url, {
    required Set<String> repositories,
    required Set<String> allowedHosts,
  }) => parseExtensionManifest(
    row,
    url,
    repositories: repositories,
    allowedHosts: allowedHosts,
  );

  Future<Json> repository(String url) async {
    final activeRepos = await effectiveRepositories();
    final activeHosts = await effectiveAllowedHosts();
    final data =
        jsonDecode(
              await _fetch(url, 'index.json', knownRepositories: activeRepos),
            )
            as Json;
    final rows = data['extensions'] as List<dynamic>;
    if (data['schema'] != 1 || rows.length > 256) {
      throw const FormatException('Invalid index');
    }
    final ids = <String>{};
    final entries = <Json>[];
    for (final rawItem in rows) {
      if (rawItem is! Map<String, dynamic>) {
        throw const FormatException('Invalid index');
      }
      final isHiddenAdult = standardOnly && rawItem['isAdult'] == true;
      final Set<String> rowHosts;
      if (isHiddenAdult) {
        final rawHosts = rawItem['hosts'];
        if (rawHosts is! List<dynamic> ||
            !rawHosts.every((host) => host is String)) {
          throw const FormatException('Invalid index');
        }
        rowHosts = rawHosts.cast<String>().toSet();
      } else {
        rowHosts = activeHosts;
      }
      final metadata = _manifest(
        rawItem,
        url,
        repositories: activeRepos,
        allowedHosts: rowHosts,
      );
      if (!ids.add(metadata['id'] as String)) {
        throw const FormatException('Duplicate ID');
      }
      if (!isHiddenAdult) entries.add(metadata);
    }
    return {'extensions': entries};
  }

  /// Fetches and structurally validates an external repository index before the
  /// administrator explicitly approves the repository URL and its hosts.
  Future<Json> previewRepository(String rawUrl) async {
    final url = validateRepositoryUrl(rawUrl);
    final raw = await _transport.read(Uri.parse(url), limit: 524288);
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data['schema'] != 1 ||
        data['extensions'] is! List<dynamic>) {
      throw const FormatException('Invalid index');
    }
    final rows = data['extensions'] as List<dynamic>;
    if (rows.length > 256) {
      throw const FormatException('Invalid index');
    }
    final ids = <String>{};
    final entries = <Json>[];
    final declaredHosts = <String>{};
    for (final rawItem in rows) {
      if (rawItem is! Map<String, dynamic>) {
        throw const FormatException('Invalid index');
      }
      final rawHosts = rawItem['hosts'];
      if (rawHosts is! List<dynamic> ||
          !rawHosts.every((host) => host is String)) {
        throw const FormatException('Invalid index');
      }
      final rowHosts = rawHosts.cast<String>().toSet();
      final metadata = parseExtensionManifest(
        rawItem,
        url,
        repositories: {url},
        allowedHosts: rowHosts,
      );
      if (!ids.add(metadata['id'] as String)) {
        throw const FormatException('Duplicate ID');
      }
      if (!standardOnly || metadata['isAdult'] == false) {
        entries.add(metadata);
        declaredHosts.addAll(rowHosts);
      }
    }
    final existingHosts = await effectiveAllowedHosts();
    final existingRepos = await effectiveRepositories();
    final sortedDeclared = declaredHosts.toList()..sort();
    final newHosts = sortedDeclared
        .where((host) => !existingHosts.contains(host))
        .toList();
    return {
      'url': url,
      'alreadyConfigured': existingRepos.contains(url),
      'extensions': entries,
      'declaredHosts': sortedDeclared,
      'newHosts': newHosts,
    };
  }

  Future<Json> addRepository(String rawUrl, List<String> rawHosts) =>
      _locks.exclusive('_repositories', () async {
        final url = validateRepositoryUrl(rawUrl);
        final hosts = validateApprovedHosts(rawHosts);
        if (repositories.contains(url)) {
          throw const FormatException('repository_already_exists');
        }
        await _repoRegistry.add(
          ThirdPartyRepositoryRecord(url: url, hosts: hosts),
        );
        return {'url': url, 'hosts': hosts};
      });

  Future<void> removeRepository(String rawUrl) =>
      _locks.exclusive('_repositories', () async {
        final url = validateRepositoryUrl(rawUrl);
        if (repositories.contains(url)) {
          throw StateError(
            'Environment-configured repositories cannot be removed from settings',
          );
        }
        if (await root.exists()) {
          await for (final entry in root.list(followLinks: false)) {
            final base = path.basename(entry.path);
            final name = path.basenameWithoutExtension(base);
            if (entry is File &&
                path.extension(base) == '.json' &&
                extensionIdPattern.hasMatch(name)) {
              try {
                final raw = jsonDecode(await entry.readAsString());
                if (raw is Map<String, dynamic> && raw['repository'] == url) {
                  throw StateError('repository_in_use');
                }
              } on FormatException {
                continue;
              }
            }
          }
        }
        await _repoRegistry.remove(url);
      });

  /// Reads a single cached store product and active artwork hosts for the
  /// authenticated artwork proxy. Fails closed (`null`) on any mismatch.
  Future<({Json product, Set<String> extraArtworkHosts})?>
  readCachedStoreProduct(
    String storeId,
    String accountId,
    String productId,
  ) async {
    if (!storeIdPattern.hasMatch(storeId) ||
        !isValidStoreAccountId(accountId)) {
      return null;
    }
    final Json data;
    try {
      data = await _load(storeId);
    } on Object {
      return null;
    }
    if (data['kind'] != 'store' || data['enabled'] != true) return null;
    final product = await _catalogCache.findCachedProduct(
      data,
      productId,
      accountId: accountId,
    );
    if (product == null) return null;
    return (
      product: product,
      extraArtworkHosts: await effectiveAllowedHosts(),
    );
  }

  /// Reads all cached products across enabled store extensions and accounts
  /// (default account first). Never throws on an individual unreadable cache.
  Future<List<({String store, String account, Json product})>>
  readAllCachedStoreProducts() async {
    if (secretKey == null || !await root.exists()) return const [];
    final storeIds = <String>[];
    await for (final entry in root.list(followLinks: false)) {
      final base = path.basename(entry.path);
      final id = path.basenameWithoutExtension(base);
      if (entry is File &&
          path.extension(base) == '.json' &&
          storeIdPattern.hasMatch(id)) {
        storeIds.add(id);
      }
    }
    storeIds.sort();
    final results = <({String store, String account, Json product})>[];
    for (final id in storeIds) {
      final Json data;
      try {
        data = await _load(id);
      } on Object {
        continue;
      }
      if (data['kind'] != 'store' || data['enabled'] != true) continue;
      final List<String> accountIds;
      try {
        accountIds = (await _secrets.listSecretAccountIds(id))
          ..sort((a, b) {
            if (a == defaultStoreAccountId) return -1;
            if (b == defaultStoreAccountId) return 1;
            return a.compareTo(b);
          });
      } on Object {
        continue;
      }
      for (final accountId in accountIds) {
        final List<Json> products;
        try {
          products = await _catalogCache.readCachedProducts(
            data,
            accountId: accountId,
          );
        } on Object {
          continue;
        }
        for (final product in products) {
          results.add((store: id, account: accountId, product: product));
        }
      }
    }
    return results;
  }

  Future<Json> _load(String id) async {
    final activeRepos = await effectiveRepositories();
    final activeHosts = await effectiveAllowedHosts();
    final raw =
        jsonDecode(await _secrets.extensionFile(id, 'json').readAsString())
            as Json;
    final metadata = _manifest(
      raw,
      raw['repository'] as String,
      repositories: activeRepos,
      allowedHosts: activeHosts,
    );
    if (metadata['id'] != id ||
        standardOnly && metadata['isAdult'] == true ||
        sha256.convert(utf8.encode(raw['source'] as String)).toString() !=
            metadata['sha256']) {
      throw StateError('Extension unavailable');
    }
    return {
      ...metadata,
      'source': raw['source'],
      'enabled': raw['enabled'],
      // Pre-revision installations are upgraded on the next local write.
      'generation': raw['generation'] as String?,
    };
  }

  Future<List<Json>> _storeAccountRows(
    Json data,
    BundledStorePolicy? policy,
    List<String> secretAccountIds, {
    required Set<String> activeHosts,
  }) async {
    final name = data['id'] as String;
    final hasDefaultSecret = secretAccountIds.contains(defaultStoreAccountId);
    final registered = await _accounts.list(
      name,
      hasDefaultSecret: hasDefaultSecret,
    );
    final byId = {for (final item in registered) item.id: item};
    for (final secretAccountId in secretAccountIds) {
      byId.putIfAbsent(
        secretAccountId,
        () => StoreAccountRecord(id: secretAccountId),
      );
    }
    final orderedIds = byId.keys.toList()
      ..sort((a, b) {
        if (a == defaultStoreAccountId) return -1;
        if (b == defaultStoreAccountId) return 1;
        return a.compareTo(b);
      });
    final accountRows = <Json>[];
    for (final accountId in orderedIds) {
      final record = byId[accountId]!;
      final secretExists = secretAccountIds.contains(accountId);
      final accountRow = <String, dynamic>{
        'id': record.id,
        'label': record.label,
        'configured': secretExists && secretKey != null,
        'credentialInvalid': false,
        'canMirror': false,
        'canListUploads': false,
      };
      if (secretExists && secretKey != null) {
        try {
          final credential = (await _secrets.readCredential(
            data,
            accountId: accountId,
          ))!;
          if (policy != null && policy.requiresSteamDepot) {
            final steam = SteamCredential.parse(credential);
            accountRow['canMirror'] = policy.canMirrorFor(
              standardOnly: standardOnly,
              hasSteamDepot: steamDepot != null,
              hasSteamUsername: steam.canDownloadDepot,
            );
            accountRow['steamOs'] = steam.operatingSystem;
            if (steam.username != null) {
              accountRow['steamUsername'] = steam.username;
            }
            accountRow['privateAppIds'] = steam.privateAppIds;
          } else if (policy != null && policy.supportsStoreAccount) {
            final storeCredential = BundledStorePolicy.parseAccount(
              data,
              credential,
              activeHosts,
            );
            accountRow['authType'] = storeCredential.authType;
            if (storeCredential.accountHint case final String hint) {
              accountRow['accountHint'] = hint;
            }
            accountRow['canMirror'] = policy.canMirrorFor(
              standardOnly: standardOnly,
              hasSteamDepot: false,
              hasDlsiteWorker: dlsiteWorker != null,
              credential: storeCredential,
            );
            accountRow['canListUploads'] = policy.canListUploadsFor(
              data,
              storeCredential,
            );
          }
        } on Object {
          // Keep the account visible so its credential can be replaced
          // after a key or approved-host change.
          accountRow['credentialInvalid'] = true;
        }
      }
      accountRows.add(accountRow);
    }
    return accountRows;
  }

  Future<Json> catalog() async {
    final rows = <Json>[];
    final uiRepos = await _repoRegistry.list();
    final activeHosts = await effectiveAllowedHosts();
    if (await root.exists()) {
      // Single directory pass shared across manifest loading, review digests,
      // and store account rows.
      final fileNames = <String>[];
      final manifestIds = <String>[];
      await for (final entry in root.list(followLinks: false)) {
        final base = path.basename(entry.path);
        fileNames.add(base);
        final name = path.basenameWithoutExtension(base);
        if (entry is File &&
            path.extension(base) == '.json' &&
            extensionIdPattern.hasMatch(name)) {
          manifestIds.add(name);
        }
      }
      for (final name in manifestIds) {
        try {
          final data = await _load(name);
          final secretAccountIds = _secrets.extractSecretAccountIds(
            name,
            fileNames,
          );
          final accountsDigest = await _accounts.digest(name);
          final review = await _secrets.reviewInstallation(
            data,
            accountsDigest: accountsDigest,
            secretAccountIds: secretAccountIds,
          );
          data.remove('source');
          data.remove('generation');
          data['revision'] = review.revision;
          data['configured'] = review.configured;
          final policy = BundledStorePolicy.of(data);
          if (data['kind'] == 'store') {
            if (policy != null) {
              data['authMode'] = policy.authMode.name;
              if (policy.requiresSteamDepot) {
                data['steamDepotAvailable'] = steamDepot != null;
              }
              if (policy.requiresDlsiteWorker) {
                data['dlsiteWorkerAvailable'] = dlsiteWorker != null;
              }
              if (data['id'] == 'store-gog') {
                data['oauthAvailable'] = true;
              } else if (data['id'] == 'store-itch') {
                data['oauthAvailable'] = _storeAuth.itchOAuthAvailable;
              }
            }
            final accountRows = await _storeAccountRows(
              data,
              policy,
              secretAccountIds,
              activeHosts: activeHosts,
            );
            data['accounts'] = accountRows;
            data['configured'] = accountRows.any(
              (row) => row['configured'] == true,
            );
            data['credentialInvalid'] =
                accountRows.isNotEmpty &&
                accountRows.every((row) => row['credentialInvalid'] == true);
            if (policy != null) {
              data['canMirror'] = accountRows.any(
                (row) => row['canMirror'] == true,
              );
              data['canListUploads'] = accountRows.any(
                (row) => row['canListUploads'] == true,
              );
            }
          }
          rows.add(data);
        } on Object {
          // Fail closed on tampering, repository removal or a policy change.
          continue;
        }
      }
    }
    rows.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    final seenRepos = <String>{'bundled'};
    final orderedRepos = <String>['bundled'];
    final repoDetails = <Json>[
      {
        'url': 'bundled',
        'source': 'bundled',
        'hosts': const <String>[],
        'removable': false,
      },
    ];
    for (final url in repositories) {
      if (seenRepos.add(url)) {
        orderedRepos.add(url);
        repoDetails.add({
          'url': url,
          'source': 'env',
          'hosts': const <String>[],
          'removable': false,
        });
      }
    }
    for (final record in uiRepos) {
      if (seenRepos.add(record.url)) {
        orderedRepos.add(record.url);
        repoDetails.add({
          'url': record.url,
          'source': 'ui',
          'hosts': record.hosts,
          'removable': true,
        });
      }
    }
    final sortedHosts = activeHosts.toList()..sort();
    return {
      'extensions': rows,
      'repositories': orderedRepos,
      'repositoryDetails': repoDetails,
      'allowedHosts': sortedHosts,
    };
  }

  Future<void> install(
    String url,
    String id, {
    String? expectedDigest,
    String? expectedApproval,
    String? expectedRevision,
  }) => _locks.exclusive(id, () async {
    final file = _secrets.extensionFile(id, 'json');
    final index = await repository(url);
    final metadata = (index['extensions'] as List<Json>).singleWhere(
      (entry) => entry['id'] == id,
      orElse: () => throw ExtensionReviewChanged(),
    );
    if ((expectedDigest != null && metadata['sha256'] != expectedDigest) ||
        (expectedApproval != null &&
            metadata['approval'] != expectedApproval)) {
      throw ExtensionReviewChanged();
    }
    var enabled = true;
    String? oldApproval;
    if (await file.exists()) {
      final old = await _load(id);
      oldApproval = old['approval'] as String?;
      final oldReview = await _secrets.reviewInstallation(
        old,
        accountsDigest: await _accounts.digest(id),
      );
      if ((expectedApproval != null || expectedRevision != null) &&
          expectedRevision != oldReview.revision) {
        throw ExtensionReviewChanged();
      }
      if (old['repository'] != url || old['authHost'] != metadata['authHost']) {
        throw StateError(
          'Remove the previous installation before changing trust',
        );
      }
      enabled = old['enabled'] as bool;
    } else if (expectedRevision != null) {
      throw ExtensionReviewChanged();
    }
    final source = await _fetch(url, 'sources/$id.js');
    if (sha256.convert(utf8.encode(source)).toString() != metadata['sha256']) {
      throw StateError('Extension digest mismatch');
    }
    await _secrets.saveInstallation(file, {
      ...metadata,
      'source': source,
      'enabled': enabled,
    });
    if (oldApproval != null && oldApproval != metadata['approval']) {
      await _catalogCache.clearAll(id);
    }
  });

  // Check the normalized manifest while the per-extension lock is held.
  // A repository cannot supply its own approval in the saved manifest.
  Future<Json> _reviewed(
    String id,
    String? expectedApproval,
    String? expectedRevision,
  ) async {
    if ((expectedApproval != null || expectedRevision != null) &&
        !await _secrets.extensionFile(id, 'json').exists()) {
      throw ExtensionReviewChanged();
    }
    final data = await _load(id);
    final review = await _secrets.reviewInstallation(
      data,
      accountsDigest: await _accounts.digest(id),
    );
    if ((expectedApproval != null || expectedRevision != null) &&
        (data['approval'] != expectedApproval ||
            expectedRevision != review.revision)) {
      throw ExtensionReviewChanged();
    }
    return data;
  }

  Future<void> configure(
    String id,
    String action, {
    String? expectedApproval,
    String? expectedRevision,
  }) => _locks.exclusive(id, () async {
    final file = _secrets.extensionFile(id, 'json');
    if (action == 'remove') {
      // An operator can still purge corrupt or policy-hidden files locally.
      // Remote administration always supplies a nonempty approval.
      if (expectedApproval != null || expectedRevision != null) {
        await _reviewed(id, expectedApproval, expectedRevision);
      }
      await _catalogCache.clearAll(id);
      await _secrets.deleteAllCredentials(id);
      await _accounts.delete(id);
      if (id == 'store-steam') {
        await steamDepot?.clearAllSecondarySessions();
      }
      if (await file.exists()) await file.delete();
      return;
    }
    if (action != 'enable' && action != 'disable') {
      throw const FormatException('Unknown action');
    }
    final data = await _reviewed(id, expectedApproval, expectedRevision);
    await _secrets.saveInstallation(file, {
      ...data,
      'enabled': action == 'enable',
    });
  });

  Future<_PreparedCredential> _prepareCredentialValue(
    Json data,
    String credential, {
    required String accountId,
  }) async {
    final id = data['id'] as String;
    if (isMetadataExportExtension(data)) {
      final rows = parseMetadataExportRows(credential);
      final result = await worker.invoke(
        script: data['source'] as String,
        operation: 'validate',
        input: {'standardOnly': standardOnly, 'records': rows},
        fetch: (_, _) => throw StateError('Offline metadata provider'),
        configured: true,
      );
      if (result['valid'] != true) {
        throw const FormatException('Invalid metadata export');
      }
      return _CredentialWrite(credential);
    }
    final exchange = tryParseStoreCredentialExchange(data, credential);
    if (exchange != null) {
      // Verify manifest compatibility before performing any external exchange.
      if (BundledStorePolicy.requiresAccountUpdate(data)) {
        throw StateError('Update the store extension first');
      }
      return switch (exchange) {
        GogOAuthCodeExchange(:final codeOrUrl) => () async {
          final tokens = await _storeAuth.exchangeGogCode(codeOrUrl);
          return _CredentialWrite(
            GogOAuthCredential(
              refreshToken: tokens.refreshToken,
            ).toStorageString(),
            initialSession: <String, dynamic>{
              'accessToken': tokens.accessToken,
              'refreshToken': tokens.refreshToken,
              'expiresAt': tokens.expiresAt.toIso8601String(),
            },
          );
        }(),
        ItchOAuthCodeExchange(:final code, :final state) => () async {
          final tokens = await _storeAuth.exchangeItchCode(code, state);
          return _CredentialWrite(
            ItchOAuthCredential(
              accessToken: tokens.accessToken,
              refreshToken: tokens.refreshToken,
            ).toStorageString(),
            initialSession: <String, dynamic>{
              'accessToken': tokens.accessToken,
              if (tokens.refreshToken != null)
                'refreshToken': tokens.refreshToken,
              if (tokens.expiresAt != null)
                'expiresAt': tokens.expiresAt!.toIso8601String(),
            },
          );
        }(),
        JastLoginExchange(:final email, :final password) => () async {
          final login = await _storeAuth.loginJast(
            email,
            password,
            accountId: accountId,
          );
          return switch (login) {
            JastMagicLinkChallenge(:final state, :final pairingNumber) =>
              _CredentialResponse({
                'twoFactorRequired': true,
                'mode': 'magic_link',
                'state': state,
                'pairingNumber': pairingNumber,
                'methods': const ['email'],
              }),
            JastTwoFactorChallenge(:final state, :final methods) =>
              _CredentialResponse({
                'twoFactorRequired': true,
                'mode': 'code',
                'state': state,
                'methods': methods,
              }),
            JastLoginTokens(
              :final accessToken,
              :final refreshToken,
              :final expiresAt,
            ) =>
              _CredentialWrite(
                (refreshToken != null
                        ? JastSessionCredential(
                            refreshToken: refreshToken,
                            email: email,
                          )
                        : JastLoginCredential(email: email, password: password))
                    .toStorageString(),
                initialSession: <String, dynamic>{
                  'accessToken': accessToken,
                  'refreshToken': ?refreshToken,
                  'expiresAt': expiresAt.toIso8601String(),
                },
              ),
          };
        }(),
        JastMagicLinkStartExchange(:final email) => () async {
          final challenge = await _storeAuth.startJastMagicLink(
            email,
            accountId: accountId,
          );
          return _CredentialResponse({
            'twoFactorRequired': true,
            'mode': 'magic_link',
            'state': challenge.state,
            'pairingNumber': challenge.pairingNumber,
            'methods': const ['email'],
          });
        }(),
        JastMagicLinkPollExchange(:final state) => () async {
          final poll = await _storeAuth.pollJastMagicLink(
            state,
            accountId: accountId,
          );
          return switch (poll) {
            JastMagicLinkPending(:final state, :final pairingNumber) =>
              _CredentialResponse({
                'twoFactorRequired': true,
                'mode': 'magic_link',
                'pending': true,
                'state': state,
                'pairingNumber': pairingNumber,
                'methods': const ['email'],
              }),
            JastMagicLinkTwoFactor(:final state, :final methods) =>
              _CredentialResponse({
                'twoFactorRequired': true,
                'mode': 'code',
                'state': state,
                'methods': methods,
              }),
            JastMagicLinkApproved(
              :final accessToken,
              :final refreshToken,
              :final expiresAt,
              :final email,
            ) =>
              () {
                if (refreshToken == null) {
                  throw const FormatException('Missing JAST refresh token');
                }
                return _CredentialWrite(
                  JastSessionCredential(
                    refreshToken: refreshToken,
                    email: email,
                  ).toStorageString(),
                  initialSession: <String, dynamic>{
                    'accessToken': accessToken,
                    'refreshToken': refreshToken,
                    'expiresAt': expiresAt.toIso8601String(),
                  },
                );
              }(),
          };
        }(),
        JastTwoFactorExchange(:final state, :final code) => () async {
          final verified = await _storeAuth.verifyJastTwoFactor(
            state,
            code,
            accountId: accountId,
          );
          final refreshToken = verified.refreshToken;
          if (refreshToken == null) {
            throw const FormatException('Missing JAST refresh token');
          }
          return _CredentialWrite(
            JastSessionCredential(
              refreshToken: refreshToken,
              email: verified.email,
            ).toStorageString(),
            initialSession: <String, dynamic>{
              'accessToken': verified.accessToken,
              'refreshToken': refreshToken,
              'expiresAt': verified.expiresAt.toIso8601String(),
            },
          );
        }(),
        DlsiteLoginExchange(:final loginId, :final password) => () async {
          final worker = dlsiteWorker;
          if (worker == null) {
            throw StateError('DLsite worker unavailable');
          }
          final cookies = await worker.login(
            loginId: loginId,
            password: password,
            timeout: const Duration(seconds: 25),
          );
          return _CredentialWrite(
            DlsiteLoginCredential(
              loginId: loginId,
              password: password,
            ).toStorageString(),
            initialSession: <String, dynamic>{'cookies': cookies},
          );
        }(),
      };
    }
    if (BundledStorePolicy.supportsAccount(data)) {
      final storeCredential = BundledStorePolicy.parseAccount(
        data,
        credential,
        await effectiveAllowedHosts(),
      );
      if (BundledStorePolicy.requiresAccountUpdate(data) &&
          (!storeCredential.hasSession || storeCredential.purchases.isNotEmpty)) {
        throw StateError('Update the store extension first');
      }
      return _CredentialWrite(credential);
    }
    if (data['repository'] == 'bundled' && id == 'store-steam') {
      SteamCredential? existingSteam;
      try {
        final rawExisting = await _secrets.readCredential(
          data,
          accountId: accountId,
        );
        if (rawExisting != null) {
          existingSteam = SteamCredential.parse(rawExisting);
        }
      } on Object {
        // Allow replacing a corrupt or unparseable credential cleanly.
      }
      final steam = SteamCredential.parseForUpdate(
        credential,
        existing: existingSteam,
      );
      if (steam.canDownloadDepot &&
          BundledStorePolicy.requiresSteamDepotUpdate(data)) {
        throw StateError('Update the store extension first');
      }
      if (steam.privateAppIds.isNotEmpty &&
          BundledStorePolicy.requiresSteamPrivateAppIdsUpdate(data)) {
        throw StateError('Update the store extension first');
      }
      return _CredentialWrite(steam.toStorageString());
    }
    if (data['authHost'] == null || !asciiTokenPattern.hasMatch(credential)) {
      throw StateError('Credential unavailable');
    }
    return _CredentialWrite(credential);
  }

  Future<Json> setCredential(
    String id,
    String credential, {
    String accountId = defaultStoreAccountId,
    String? label,
    String? expectedApproval,
    String? expectedRevision,
  }) => _locks.exclusive(id, () async {
    if (!isValidStoreAccountId(accountId) ||
        (label != null && !isValidStoreAccountLabel(label))) {
      throw const FormatException('Invalid store account');
    }
    final data = await _reviewed(id, expectedApproval, expectedRevision);
    final isStore = data['kind'] == 'store';
    if (!isStore && accountId != defaultStoreAccountId) {
      throw const FormatException(
        'Multiple accounts are only supported for stores',
      );
    }
    if (credential.isEmpty) {
      // A save followed by a clear must not restore an older empty revision.
      await _secrets.saveInstallation(_secrets.extensionFile(id, 'json'), data);
      await _catalogCache.clear(id, accountId: accountId);
      await _secrets.deleteCredential(id, accountId: accountId);
      if (isStore) {
        await _accounts.remove(
          id,
          accountId,
          hasDefaultSecret: await _secrets.secretFile(id).exists(),
        );
        if (accountId != defaultStoreAccountId &&
            data['repository'] == 'bundled' &&
            id == 'store-steam') {
          await steamDepot?.clearAccountSession(accountId);
        }
      }
      return <String, dynamic>{};
    }
    if (secretKey == null) throw StateError('No extension secret key');
    String resolvedLabel = '';
    if (isStore) {
      final hasDefaultSecret = await _secrets.secretFile(id).exists();
      final existingRecords = await _accounts.list(
        id,
        hasDefaultSecret: hasDefaultSecret,
      );
      final existingRecord = existingRecords
          .where((item) => item.id == accountId)
          .firstOrNull;
      if (existingRecord == null &&
          existingRecords.length >= StoreAccountRegistry.maxAccounts) {
        throw StateError('Store account limit reached');
      }
      resolvedLabel = label?.trim() ?? existingRecord?.label ?? '';
    }
    final prepared = await _prepareCredentialValue(
      data,
      credential,
      accountId: accountId,
    );
    if (prepared is _CredentialResponse) {
      return prepared.payload;
    }
    final write = prepared as _CredentialWrite;
    if (isStore) {
      await _secrets.writeCredential(
        data,
        write.secretValue,
        accountId: accountId,
        beforePersist: () => _catalogCache.clear(id, accountId: accountId),
      );
      if (write.initialSession != null) {
        await _secrets.writeSession(
          data,
          write.initialSession!,
          accountId: accountId,
        );
      }
      await _accounts.upsert(
        id,
        StoreAccountRecord(id: accountId, label: resolvedLabel),
        hasDefaultSecret: await _secrets.secretFile(id).exists(),
      );
    } else {
      await _secrets.writeCredential(
        data,
        write.secretValue,
        accountId: accountId,
        beforePersist: () => _catalogCache.clear(id, accountId: accountId),
      );
    }
    return <String, dynamic>{};
  });

  Future<Json> invoke(
    String id,
    String operation,
    Json input, {
    String accountId = defaultStoreAccountId,
  }) => _locks.account(id, accountId, () async {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    if (operation == 'download') {
      throw const FormatException('Use the dedicated download method');
    }
    final data = await _load(id);
    if (data['kind'] != 'store' && accountId != defaultStoreAccountId) {
      throw const FormatException(
        'Multiple accounts are only supported for stores',
      );
    }
    if (data['kind'] == 'store' && {'cached', 'refresh'}.contains(operation)) {
      return _catalogCache.loadOrRefresh(
        data,
        operation == 'refresh',
        input.containsKey('page') ? input['page'] : 1,
        accountId: accountId,
        run: (op, opInput) => _run(data, op, opInput, accountId: accountId),
      );
    }
    return _run(data, operation, input, accountId: accountId);
  });

  /// Sync only after the operator enables polling. A failure in one store
  /// must not prevent another provider from updating its catalog.
  Timer? startStoreSync({Map<String, String>? env}) =>
      _syncRunner.start(env: env);

  Future<void> syncConfigured() => _syncRunner.syncConfigured();

  Future<Json> _run(
    Json data,
    String operation,
    Json input, {
    String accountId = defaultStoreAccountId,
    bool retried = false,
  }) async {
    if (data['enabled'] != true) throw StateError('Extension disabled');
    final hosts = (data['hosts'] as List<dynamic>).cast<String>().toSet();
    final credential = await _secrets.readCredential(
      data,
      accountId: accountId,
    );
    final activeHosts = await effectiveAllowedHosts();
    final storeCredential =
        BundledStorePolicy.supportsAccount(data) && credential != null
        ? BundledStorePolicy.parseAccount(data, credential, activeHosts)
        : null;
    final policy = BundledStorePolicy.of(data);
    final steam = policy?.requiresSteamDepot ?? false;
    final steamCredential = steam && credential != null
        ? SteamCredential.parse(credential)
        : null;
    if (storeCredential != null &&
        standardOnly &&
        storeCredential.purchases[input['id']]?['isAdult'] == true) {
      if (operation == 'download') {
        throw const DownloadFailureException(
          DownloadFailureReason.contentDenied,
        );
      }
      throw StateError('Content denied');
    }
    if (policy?.requiresDlsiteWorker == true &&
        storeCredential is DlsiteLoginCredential) {
      final worker = dlsiteWorker;
      if (worker == null) {
        throw StateError('DLsite worker unavailable');
      }
      if (operation == 'download') {
        return {'id': input['id'], 'type': 'dlsiteWorker'};
      }
      if (operation != 'sync' && operation != 'catalog') {
        throw const FormatException('Unsupported operation');
      }
      final cookies = await _sessions.resolveDlsiteCookies(
        data,
        storeCredential,
        accountId: accountId,
      );
      ({List<Json> items, List<Json>? cookies}) fetched;
      try {
        fetched = await worker.purchases(
          cookies: cookies,
          standardOnly: standardOnly,
        );
      } on DownloadFailureException catch (error) {
        if (error.reason != DownloadFailureReason.storeSessionExpired) {
          rethrow;
        }
        final freshCookies = await _sessions.resolveDlsiteCookies(
          data,
          storeCredential,
          accountId: accountId,
          forceLogin: true,
        );
        fetched = await worker.purchases(
          cookies: freshCookies,
          standardOnly: standardOnly,
        );
      }
      if (fetched.cookies != null && fetched.cookies!.isNotEmpty) {
        await _secrets.writeSession(
          data,
          {'cookies': fetched.cookies},
          accountId: accountId,
        );
      }
      final rows = [
        for (final row in fetched.items)
          if (!standardOnly || row['isAdult'] == false)
            {...row, 'canDownload': true},
      ];
      return {'store': 'DLsite', 'items': rows, 'more': false};
    }
    final isRefreshable = _sessions.isRefreshable(storeCredential);
    final isNonRefreshableAuth =
        storeCredential is ApiTokenCredential ||
        (storeCredential is ItchOAuthCredential && !isRefreshable);
    final token = storeCredential == null
        ? credential
        : await _sessions.resolveBearerToken(
            data,
            storeCredential,
            accountId: accountId,
            forceRefresh: retried,
          );
    var sawUnauthorized = false;
    final Json result;
    try {
      result = await worker.invoke(
        script: data['source'] as String,
        operation: operation,
        input: {
          ...input,
          'standardOnly': standardOnly,
          if (steam) ...{
            'steamId': steamCredential?.steamId,
            'privateAppIds': steamCredential?.privateAppIds ?? const <String>[],
          },
          if (isMetadataExportExtension(data))
            'records': parseMetadataExportRows(credential ?? '[]'),
          if (storeCredential != null) ...{
            'owned': storeCredential.redactedPurchases(
              standardOnly: standardOnly,
            ),
            'exportOnly': !storeCredential.hasSession,
          },
        },
        configured: credential != null,
        fetch: (uri, body) async {
          validateAllowedHttpsOrigin(uri, hosts);
          try {
            return await _transport.read(
              uri,
              body: body,
              authorization: authorizationHeaderFor(data, uri, token),
            );
          } on UpstreamHttpException catch (error) {
            if (error.statusCode == HttpStatus.unauthorized) {
              sawUnauthorized = true;
            }
            rethrow;
          }
        },
      );
    } on Object {
      if (sawUnauthorized) {
        if (isRefreshable) {
          if (!retried) {
            return _run(
              data,
              operation,
              input,
              accountId: accountId,
              retried: true,
            );
          }
          throw const DownloadFailureException(
            DownloadFailureReason.storeSessionExpired,
          );
        }
        if (isNonRefreshableAuth) {
          throw const DownloadFailureException(
            DownloadFailureReason.storeSessionExpired,
          );
        }
      }
      rethrow;
    }
    if (standardOnly && result['isAdult'] == true) {
      if (operation == 'download') {
        throw const DownloadFailureException(
          DownloadFailureReason.contentDenied,
        );
      }
      throw StateError('Content denied');
    }
    if (operation == 'download' && storeCredential != null) {
      try {
        return await downloads.resolveAccountDownload(
          data: data,
          credential: storeCredential,
          token: token,
          input: input,
          result: result,
          transport: _transport,
        );
      } on UpstreamHttpException catch (error) {
        if (error.statusCode == HttpStatus.unauthorized) {
          if (isRefreshable) {
            if (!retried) {
              return _run(
                data,
                operation,
                input,
                accountId: accountId,
                retried: true,
              );
            }
            throw const DownloadFailureException(
              DownloadFailureReason.storeSessionExpired,
            );
          }
          if (isNonRefreshableAuth) {
            throw const DownloadFailureException(
              DownloadFailureReason.storeSessionExpired,
            );
          }
        }
        rethrow;
      }
    }
    if (storeCredential != null &&
        storeCredential.hasSession &&
        (operation == 'sync' || operation == 'catalog')) {
      for (final row in (result['items'] as List<dynamic>).cast<Json>()) {
        final product = storeCredential.purchases[row['id']];
        if (row['isAdult'] == true || product?['isAdult'] == true) {
          row['isAdult'] = true;
        } else if (product?['isAdult'] == false) {
          row['isAdult'] = false;
        }
        row['canDownload'] = storeCredential.purchases.isEmpty
            ? true
            : product != null;
      }
    }
    if (result['items'] case final List<dynamic> rows when standardOnly) {
      final isStore = data['kind'] == 'store';
      final allowUnratedCatalog = policy?.allowsUnratedCatalog ?? false;
      rows.removeWhere(
        (row) =>
            row is! Json ||
            row['isAdult'] == true ||
            (isStore && !allowUnratedCatalog && row['isAdult'] != false),
      );
      if (isStore && allowUnratedCatalog) {
        for (final row in rows.cast<Json>()) {
          if (row['isAdult'] != false) {
            row['canDownload'] = false;
          }
        }
      }
    }
    if (operation == 'download') {
      result.remove('liveDownload');
    }
    return result;
  }

  Future<File> download(
    String id,
    String productId,
    Directory stage, {
    String accountId = defaultStoreAccountId,
    required String snapshot,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
  }) => _locks.account(id, accountId, () async {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    if (cancelled?.call() == true) throw StateError('Download cancelled');
    final data = await _load(id);
    if (data['kind'] != 'store') throw StateError('Store required');
    // Check the exact reviewed catalog under the same lock as credential
    // lookup and staging. A refresh can reuse a product ID for other bytes.
    if (snapshot.isEmpty ||
        !await _catalogCache.exists(id, accountId: accountId)) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    final catalog = await _catalogCache.loadOrRefresh(
      data,
      false,
      1,
      accountId: accountId,
      run: (op, opInput) => _run(data, op, opInput, accountId: accountId),
      requireProduct: productId,
    );
    final product = catalog['selected'] as Json;
    if (catalog['snapshot'] != snapshot || product['canDownload'] == false) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    if (standardOnly && product['isAdult'] != false) {
      throw const DownloadFailureException(DownloadFailureReason.contentDenied);
    }
    final result = await _run(data, 'download', {
      'id': productId,
      if (product.containsKey('catalogPage')) 'page': product['catalogPage'],
    }, accountId: accountId);
    if (result['type'] == 'steamDepot' && result['id'] == productId) {
      final depot = steamDepot;
      final policy = BundledStorePolicy.of(data);
      if (depot == null || !(policy?.requiresSteamDepot ?? false)) {
        throw StateError('No supported download');
      }
      final credential = await _secrets.readCredential(
        data,
        accountId: accountId,
      );
      if (credential == null) throw StateError('Store unavailable');
      final steamCredential = SteamCredential.parse(credential);
      if (!steamCredential.canDownloadDepot) {
        throw StateError('Steam username required for depot downloads');
      }
      return depot.download(
        appId: productId,
        username: steamCredential.username!,
        operatingSystem: steamCredential.operatingSystem,
        accountId: accountId,
        stage: stage,
        cancelled: cancelled,
        onProgress: onProgress,
      );
    }
    if (result['type'] == 'dlsiteWorker' && result['id'] == productId) {
      final worker = dlsiteWorker;
      final policy = BundledStorePolicy.of(data);
      if (worker == null || !(policy?.requiresDlsiteWorker ?? false)) {
        throw StateError('No supported download');
      }
      final credential = await _secrets.readCredential(
        data,
        accountId: accountId,
      );
      if (credential == null) throw StateError('Store unavailable');
      final storeCredential = BundledStorePolicy.parseAccount(
        data,
        credential,
        await effectiveAllowedHosts(),
      );
      if (storeCredential is! DlsiteLoginCredential) {
        throw StateError('No supported download');
      }
      final cookies = await _sessions.resolveDlsiteCookies(
        data,
        storeCredential,
        accountId: accountId,
      );
      try {
        return await worker.download(
          cookies: cookies,
          productId: productId,
          standardOnly: standardOnly,
          stage: stage,
          cancelled: cancelled,
          onProgress: onProgress,
        );
      } on DownloadFailureException catch (error) {
        if (error.reason != DownloadFailureReason.storeSessionExpired) {
          rethrow;
        }
        final freshCookies = await _sessions.resolveDlsiteCookies(
          data,
          storeCredential,
          accountId: accountId,
          forceLogin: true,
        );
        return worker.download(
          cookies: freshCookies,
          productId: productId,
          standardOnly: standardOnly,
          stage: stage,
          cancelled: cancelled,
          onProgress: onProgress,
        );
      }
    }
    if (result['type'] != 'https' || result['id'] != productId) {
      throw StateError('No supported download');
    }
    final uri = Uri.parse(result['url'] as String);
    final approved = BundledStorePolicy.supportsAccount(data);
    final expectedHash = downloads.checkedDownloadDigest(data, result);
    final activeHosts = await effectiveAllowedHosts();
    validateAllowedHttpsOrigin(
      uri,
      approved
          ? activeHosts
          : (data['hosts'] as List<dynamic>).cast<String>().toSet(),
    );
    if (cancelled?.call() == true) throw StateError('Download cancelled');
    return _transport.download(
      uri,
      expectedHash,
      stage,
      authorization: approved
          ? null
          : authorizationHeaderFor(
              data,
              uri,
              await _secrets.readCredential(data, accountId: accountId),
            ),
      cancelled: cancelled,
      onProgress: onProgress,
    );
  });
}

sealed class _PreparedCredential {
  const _PreparedCredential();
}

final class _CredentialWrite extends _PreparedCredential {
  const _CredentialWrite(this.secretValue, {this.initialSession});
  final String secretValue;
  final Json? initialSession;
}

final class _CredentialResponse extends _PreparedCredential {
  const _CredentialResponse(this.payload);
  final Json payload;
}
