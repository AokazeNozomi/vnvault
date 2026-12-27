import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'account_registry.dart';
import 'dlsite_worker.dart';
import 'download_failure.dart';
import 'extension_locks.dart';
import 'manifest.dart';
import 'runner.dart';
import 'secret_store.dart';
import 'steam_credential.dart';
import 'steam_depot.dart';
import 'store_account.dart';
import 'store_auth.dart';
import 'store_catalog_cache.dart';
import 'store_credential.dart';
import 'store_downloads.dart' as downloads;
import 'store_policy.dart';
import 'store_sync.dart';
import 'transport.dart';

/// Only this known conflict is safe to expose as a rejected review.
/// Network, disk and provider failures must keep their own error paths.
final class ExtensionReviewChanged extends StateError {
  ExtensionReviewChanged()
    : super('Extension changed. Review the current installation.');
}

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
    Set<String> list(String key) => (env[key] ?? '')
        .split(',')
        .map((entry) => entry.trim())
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
      allowedHosts: list('EXTENSION_HOSTS'),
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
  late final StoreAccountRegistry _accounts = StoreAccountRegistry(_secrets);
  late final StoreCatalogCache _catalogCache;
  late final StoreSyncRunner _syncRunner;
  final Set<String> repositories, allowedHosts;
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

  Future<String> _fetch(String url, String relativePath) async {
    if (url == 'bundled') {
      final file = File(path.join(bundled.path, relativePath));
      if (await file.length() > 524288) throw StateError('Oversized file');
      return file.readAsString();
    }
    if (!repositories.contains(url)) throw StateError('Repository not trusted');
    final base = Uri.parse(url);
    validateAllowedHttpsOrigin(base, {base.host});
    if (!base.path.endsWith('/index.json') || base.hasQuery) {
      throw const FormatException('Invalid repository');
    }
    final uri = base.resolve(relativePath);
    validateAllowedHttpsOrigin(uri, {base.host});
    return _transport.read(uri, limit: 524288);
  }

  Json _manifest(Json row, String url) => parseExtensionManifest(
    row,
    url,
    repositories: repositories,
    allowedHosts: allowedHosts,
  );

  Future<Json> repository(String url) async {
    final data = jsonDecode(await _fetch(url, 'index.json')) as Json;
    final rows = data['extensions'] as List<dynamic>;
    if (data['schema'] != 1 || rows.length > 256) {
      throw const FormatException('Invalid index');
    }
    final ids = <String>{};
    final entries = <Json>[];
    for (final item in rows.cast<Json>()) {
      final metadata = _manifest(item, url);
      if (!ids.add(metadata['id'] as String)) {
        throw const FormatException('Duplicate ID');
      }
      if (!standardOnly || metadata['isAdult'] == false) entries.add(metadata);
    }
    return {'extensions': entries};
  }

  Future<Json> _load(String id) async {
    final raw = jsonDecode(
      await _secrets.extensionFile(id, 'json').readAsString(),
    ) as Json;
    final metadata = _manifest(raw, raw['repository'] as String);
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
  ) async {
    final name = data['id'] as String;
    final hasDefaultSecret = await _secrets.secretFile(name).exists();
    final registered = await _accounts.list(
      name,
      hasDefaultSecret: hasDefaultSecret,
    );
    final secretAccountIds = await _secrets.listSecretAccountIds(name);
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
            final account = StoreAccount.parse(data, credential, allowedHosts);
            accountRow['authType'] = account.credential.authType;
            if (account.credential.accountHint case final String hint) {
              accountRow['accountHint'] = hint;
            }
            accountRow['canMirror'] = policy.canMirrorFor(
              standardOnly: standardOnly,
              hasSteamDepot: false,
              hasDlsiteWorker: dlsiteWorker != null,
              account: account,
            );
            accountRow['canListUploads'] = policy.canListUploadsFor(
              data,
              account,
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
    if (await root.exists()) {
      await for (final entry in root.list(followLinks: false)) {
        final name = path.basenameWithoutExtension(entry.path);
        if (entry is! File ||
            path.extension(entry.path) != '.json' ||
            !extensionIdPattern.hasMatch(name)) {
          continue;
        }
        try {
          final data = await _load(name);
          final accountsDigest = await _accounts.digest(name);
          final review = await _secrets.reviewInstallation(
            data,
            accountsDigest: accountsDigest,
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
            final accountRows = await _storeAccountRows(data, policy);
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
    return {
      'extensions': rows,
      'repositories': ['bundled', ...repositories],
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
    if (await file.exists()) {
      final old = await _load(id);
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

  Future<({String secretValue, Json? initialSession})> _prepareCredentialValue(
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
      return (secretValue: credential, initialSession: null);
    }
    final exchange = tryParseStoreCredentialExchange(data, credential);
    if (exchange != null) {
      return switch (exchange) {
        GogOAuthCodeExchange(:final codeOrUrl) => () async {
          final tokens = await _storeAuth.exchangeGogCode(codeOrUrl);
          return (
            secretValue: GogOAuthCredential(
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
          return (
            secretValue: ItchOAuthCredential(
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
          final login = await _storeAuth.loginJast(email, password);
          return (
            secretValue: JastLoginCredential(
              email: email,
              password: password,
            ).toStorageString(),
            initialSession: <String, dynamic>{
              'accessToken': login.token,
              'expiresAt': login.expiresAt.toIso8601String(),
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
          return (
            secretValue: DlsiteLoginCredential(
              loginId: loginId,
              password: password,
            ).toStorageString(),
            initialSession: <String, dynamic>{'cookies': cookies},
          );
        }(),
      };
    }
    if (StoreAccount.supported(data)) {
      final account = StoreAccount.parse(data, credential, allowedHosts);
      if (data['authHost'] != null &&
          data['version'] == '1.0.0' &&
          (!account.hasSession || account.purchases.isNotEmpty)) {
        throw StateError('Update the store extension first');
      }
      return (secretValue: credential, initialSession: null);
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
      if (steam.canDownloadDepot && data['version'] == '1.2.0') {
        throw StateError('Update the store extension first');
      }
      if (steam.privateAppIds.isNotEmpty &&
          {'1.2.0', '1.3.0'}.contains(data['version'])) {
        throw StateError('Update the store extension first');
      }
      return (secretValue: steam.toStorageString(), initialSession: null);
    }
    if (data['authHost'] == null ||
        !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(credential)) {
      throw StateError('Credential unavailable');
    }
    return (secretValue: credential, initialSession: null);
  }

  Future<void> setCredential(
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
      return;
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
    if (isStore) {
      await _secrets.writeCredential(
        data,
        prepared.secretValue,
        accountId: accountId,
        beforePersist: () => _catalogCache.clear(id, accountId: accountId),
      );
      if (prepared.initialSession != null) {
        await _secrets.writeSession(
          data,
          prepared.initialSession!,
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
        prepared.secretValue,
        accountId: accountId,
        beforePersist: () => _catalogCache.clear(id, accountId: accountId),
      );
    }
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

  Future<String?> _resolveRuntimeBearerToken(
    Json data,
    StoreAccount account, {
    required String accountId,
    bool forceRefresh = false,
  }) async {
    const refreshMargin = Duration(minutes: 5);
    final now = DateTime.now().toUtc();
    return switch (account.credential) {
      PurchaseExportCredential() => null,
      ApiTokenCredential(:final token) => token,
      ItchOAuthCredential(:final accessToken) => () async {
        final session = await _secrets.readSession(data, accountId: accountId);
        final cached = session?['accessToken'];
        return cached is String && cached.isNotEmpty ? cached : accessToken;
      }(),
      GogOAuthCredential(:final refreshToken) => () async {
        final session = await _secrets.readSession(data, accountId: accountId);
        if (!forceRefresh) {
          final cached = session?['accessToken'];
          final expiry = DateTime.tryParse(
            session?['expiresAt'] as String? ?? '',
          );
          if (cached is String &&
              cached.isNotEmpty &&
              expiry != null &&
              expiry.isAfter(now.add(refreshMargin))) {
            return cached;
          }
        }
        final activeRefresh =
            session?['refreshToken'] is String &&
                (session!['refreshToken'] as String).isNotEmpty
            ? session['refreshToken'] as String
            : refreshToken;
        final refreshed = await _storeAuth.refreshGogToken(activeRefresh);
        await _secrets.writeSession(
          data,
          {
            'accessToken': refreshed.accessToken,
            'refreshToken': refreshed.refreshToken,
            'expiresAt': refreshed.expiresAt.toIso8601String(),
          },
          accountId: accountId,
        );
        return refreshed.accessToken;
      }(),
      JastLoginCredential(:final email, :final password) => () async {
        final session = await _secrets.readSession(data, accountId: accountId);
        if (!forceRefresh) {
          final cached = session?['accessToken'];
          final expiry = DateTime.tryParse(
            session?['expiresAt'] as String? ?? '',
          );
          if (cached is String &&
              cached.isNotEmpty &&
              expiry != null &&
              expiry.isAfter(now.add(refreshMargin))) {
            return cached;
          }
        }
        final login = await _storeAuth.loginJast(email, password);
        await _secrets.writeSession(
          data,
          {
            'accessToken': login.token,
            'expiresAt': login.expiresAt.toIso8601String(),
          },
          accountId: accountId,
        );
        return login.token;
      }(),
      DlsiteLoginCredential() => null,
    };
  }

  Future<List<Json>> _resolveDlsiteCookies(
    Json data,
    DlsiteLoginCredential cred, {
    required String accountId,
    bool forceLogin = false,
  }) async {
    if (!forceLogin) {
      final session = await _secrets.readSession(data, accountId: accountId);
      final cached = session?['cookies'];
      if (cached is List && cached.isNotEmpty) {
        return cached.cast<Json>();
      }
    }
    final cookies = await dlsiteWorker!.login(
      loginId: cred.loginId,
      password: cred.password,
    );
    await _secrets.writeSession(
      data,
      {'cookies': cookies},
      accountId: accountId,
    );
    return cookies;
  }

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
    final account = StoreAccount.supported(data) && credential != null
        ? StoreAccount.parse(data, credential, allowedHosts)
        : null;
    final policy = BundledStorePolicy.of(data);
    final steam = policy?.requiresSteamDepot ?? false;
    final steamCredential = steam && credential != null
        ? SteamCredential.parse(credential)
        : null;
    if (account != null &&
        standardOnly &&
        account.purchases[input['id']]?['isAdult'] == true) {
      if (operation == 'download') {
        throw const DownloadFailureException(
          DownloadFailureReason.contentDenied,
        );
      }
      throw StateError('Content denied');
    }
    if (policy?.requiresDlsiteWorker == true &&
        account?.credential is DlsiteLoginCredential) {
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
      final loginCred = account!.credential as DlsiteLoginCredential;
      final cookies = await _resolveDlsiteCookies(
        data,
        loginCred,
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
        final freshCookies = await _resolveDlsiteCookies(
          data,
          loginCred,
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
    final isRefreshable =
        account?.credential is GogOAuthCredential ||
        account?.credential is JastLoginCredential;
    final token = account == null
        ? credential
        : await _resolveRuntimeBearerToken(
            data,
            account,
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
          if (account != null) ...{
            'owned': account.redacted(standardOnly: standardOnly),
            'exportOnly': !account.hasSession,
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
      if (sawUnauthorized && isRefreshable) {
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
    if (operation == 'download' && account != null) {
      try {
        return await downloads.resolveAccountDownload(
          data: data,
          account: account,
          token: token,
          input: input,
          result: result,
          transport: _transport,
          standardOnly: standardOnly,
        );
      } on UpstreamHttpException catch (error) {
        if (error.statusCode == HttpStatus.unauthorized && isRefreshable) {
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
        rethrow;
      }
    }
    if (account != null &&
        account.hasSession &&
        (operation == 'sync' || operation == 'catalog')) {
      for (final row in (result['items'] as List<dynamic>).cast<Json>()) {
        final product = account.purchases[row['id']];
        if (row['isAdult'] == true || product?['isAdult'] == true) {
          row['isAdult'] = true;
        } else if (product?['isAdult'] == false) {
          row['isAdult'] = false;
        }
        row['canDownload'] = account.purchases.isEmpty ? true : product != null;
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

  static String? checkedDownloadDigest(Json data, Json result) =>
      downloads.checkedDownloadDigest(data, result);

  static void validateResolveUri(
    String storeId,
    String productId,
    String raw,
    Uri uri, {
    bool standardOnly = true,
  }) => downloads.validateResolveUri(
    storeId,
    productId,
    raw,
    uri,
    standardOnly: standardOnly,
  );

  Future<File> download(
    String id,
    String productId,
    Directory stage, {
    String accountId = defaultStoreAccountId,
    required String snapshot,
    bool Function()? cancelled,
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
      final account = StoreAccount.parse(data, credential, allowedHosts);
      final loginCred = account.credential;
      if (loginCred is! DlsiteLoginCredential) {
        throw StateError('No supported download');
      }
      final cookies = await _resolveDlsiteCookies(
        data,
        loginCred,
        accountId: accountId,
      );
      try {
        return await worker.download(
          cookies: cookies,
          productId: productId,
          standardOnly: standardOnly,
          stage: stage,
          cancelled: cancelled,
        );
      } on DownloadFailureException catch (error) {
        if (error.reason != DownloadFailureReason.storeSessionExpired) {
          rethrow;
        }
        final freshCookies = await _resolveDlsiteCookies(
          data,
          loginCred,
          accountId: accountId,
          forceLogin: true,
        );
        return worker.download(
          cookies: freshCookies,
          productId: productId,
          standardOnly: standardOnly,
          stage: stage,
          cancelled: cancelled,
        );
      }
    }
    if (result['type'] != 'https' || result['id'] != productId) {
      throw StateError('No supported download');
    }
    final uri = Uri.parse(result['url'] as String);
    final approved = StoreAccount.supported(data);
    final expectedHash = checkedDownloadDigest(data, result);
    validateAllowedHttpsOrigin(
      uri,
      approved
          ? allowedHosts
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
    );
  });
}
