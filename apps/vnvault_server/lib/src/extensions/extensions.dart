import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'manifest.dart';
import 'runner.dart';
import 'secret_store.dart';
import 'steam_depot.dart';
import 'store_account.dart';
import 'store_catalog_cache.dart';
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
    ProviderTransport? transport,
  }) : _transport = transport ?? ProviderTransport(),
       _secrets = ExtensionSecretStore(root: root, secretKey: secretKey) {
    _catalogCache = StoreCatalogCache(
      secrets: _secrets,
      standardOnly: standardOnly,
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
      ProviderTransport.allow(uri, {uri.host});
    }
    return Extensions(
      root: Directory(env['EXTENSION_ROOT'] ?? 'data/extensions'),
      bundled: Directory(env['EXTENSION_BUNDLED'] ?? '../../extensions'),
      worker: ExtensionWorker(env['EXTENSION_WORKER'] ?? ''),
      repositories: repositories,
      allowedHosts: list('EXTENSION_HOSTS'),
      standardOnly: env['CONTENT_POLICY'] != 'unrestricted',
      secretKey: key,
      steamDepot: SteamDepotDownloader.fromEnvironment(env),
    );
  }

  final Directory root, bundled;
  final ExtensionWorker worker;
  final ProviderTransport _transport;
  final ExtensionSecretStore _secrets;
  late final StoreCatalogCache _catalogCache;
  final Set<String> repositories, allowedHosts;
  final bool standardOnly;
  final SecretKey? secretKey;
  final SteamDepotDownloader? steamDepot;

  final _busy = <String>{};

  Future<T> _locked<T>(String id, Future<T> Function() action) async {
    if (!_busy.add(id)) throw StateError('Extension is busy');
    try {
      return await action();
    } finally {
      _busy.remove(id);
    }
  }

  Future<String> _fetch(String url, String path) async {
    if (url == 'bundled') {
      final file = File(p.join(bundled.path, path));
      if (await file.length() > 524288) throw StateError('Oversized file');
      return file.readAsString();
    }
    if (!repositories.contains(url)) throw StateError('Repository not trusted');
    final base = Uri.parse(url);
    ProviderTransport.allow(base, {base.host});
    if (!base.path.endsWith('/index.json') || base.hasQuery) {
      throw const FormatException('Invalid repository');
    }
    final uri = base.resolve(path);
    ProviderTransport.allow(uri, {base.host});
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

  Future<Json> catalog() async {
    final rows = <Json>[];
    if (await root.exists()) {
      await for (final entry in root.list(followLinks: false)) {
        final name = p.basenameWithoutExtension(entry.path);
        if (entry is! File ||
            p.extension(entry.path) != '.json' ||
            !extensionIdPattern.hasMatch(name)) {
          continue;
        }
        try {
          final data = await _load(name);
          final review = await _secrets.reviewInstallation(data);
          data.remove('source');
          data.remove('generation');
          data['revision'] = review.revision;
          data['configured'] = review.configured;
          if (data['repository'] == 'bundled' && data['kind'] == 'store') {
            data['canMirror'] = false;
            data['canListUploads'] = false;
            if (data['configured'] == true && StoreAccount.supported(data)) {
              try {
                final account = StoreAccount.parse(
                  data,
                  (await _secrets.readCredential(data))!,
                  allowedHosts,
                );
                data['canMirror'] = account.purchases.values.any(
                  (row) => !standardOnly || row['isAdult'] == false,
                );
                data['canListUploads'] =
                    name == 'store-itch' &&
                    account.token != null &&
                    data['version'] != '1.0.0';
              } on Object {
                // Keep the installation visible so its credential can be
                // replaced after a key or approved-host change.
                data['credentialInvalid'] = true;
              }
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
  }) => _locked(id, () async {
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
      if ((expectedApproval != null || expectedRevision != null) &&
          expectedRevision !=
              (await _secrets.reviewInstallation(old)).revision) {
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
    if ((expectedApproval != null || expectedRevision != null) &&
        (data['approval'] != expectedApproval ||
            expectedRevision !=
                (await _secrets.reviewInstallation(data)).revision)) {
      throw ExtensionReviewChanged();
    }
    return data;
  }

  Future<void> configure(
    String id,
    String action, {
    String? expectedApproval,
    String? expectedRevision,
  }) => _locked(id, () async {
    final file = _secrets.extensionFile(id, 'json');
    if (action == 'remove') {
      // An operator can still purge corrupt or policy-hidden files locally.
      // Remote administration always supplies a nonempty approval.
      if (expectedApproval != null || expectedRevision != null) {
        await _reviewed(id, expectedApproval, expectedRevision);
      }
      await _catalogCache.clear(id);
      await _secrets.deleteCredential(id);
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

  Future<void> setCredential(
    String id,
    String credential, {
    String? expectedApproval,
    String? expectedRevision,
  }) => _locked(id, () async {
    final data = await _reviewed(id, expectedApproval, expectedRevision);
    if (credential.isEmpty) {
      // A save followed by a clear must not restore an older empty revision.
      await _secrets.saveInstallation(_secrets.extensionFile(id, 'json'), data);
      await _catalogCache.clear(id);
      await _secrets.deleteCredential(id);
      return;
    }
    if (secretKey == null) throw StateError('No extension secret key');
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
    } else if (StoreAccount.supported(data)) {
      final account = StoreAccount.parse(data, credential, allowedHosts);
      if (data['authHost'] != null &&
          data['version'] == '1.0.0' &&
          (!account.hasSession || account.purchases.isNotEmpty)) {
        throw StateError('Update the store extension first');
      }
    } else if (data['authHost'] == null ||
        !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(credential) ||
        data['repository'] == 'bundled' &&
            id == 'store-steam' &&
            !RegExp(r'^\d{17}:[a-zA-Z0-9]+$').hasMatch(credential)) {
      throw StateError('Credential unavailable');
    }
    await _secrets.writeCredential(
      data,
      credential,
      beforePersist: () => _catalogCache.clear(id),
    );
  });

  Future<Json> invoke(String id, String operation, Json input) =>
      _locked(id, () async {
        if (operation == 'download') {
          throw const FormatException('Use the dedicated download method');
        }
        final data = await _load(id);
        if (data['kind'] == 'store' &&
            {'cached', 'refresh'}.contains(operation)) {
          return _catalogCache.loadOrRefresh(
            data,
            operation == 'refresh',
            (input['page'] as int?) ?? 1,
            run: (op, opInput) => _run(data, op, opInput),
          );
        }
        return _run(data, operation, input);
      });

  bool _syncing = false;

  /// Sync only after the operator enables polling. A failure in one store
  /// must not prevent another provider from updating its catalog.
  Timer? startStoreSync() {
    final minutes = int.tryParse(
      Platform.environment['STORE_SYNC_MINUTES'] ?? '',
    );
    if (minutes == null ||
        minutes < 15 ||
        minutes > 10080 ||
        secretKey == null) {
      return null;
    }
    unawaited(syncConfigured());
    return Timer.periodic(
      Duration(minutes: minutes),
      (_) => unawaited(syncConfigured()),
    );
  }

  Future<void> syncConfigured() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final rows = (await catalog())['extensions'] as List<Json>;
      for (final row in rows) {
        if (row['kind'] != 'store' ||
            row['enabled'] != true ||
            row['configured'] != true) {
          continue;
        }
        try {
          await invoke(row['id'] as String, 'refresh', {});
        } on Object {
          stderr.writeln(
            'Catalog update failed for ${row["id"]}. Retaining the last successful snapshot.',
          );
        }
      }
    } on Object {
      stderr.writeln('Extension catalog is unavailable.');
    } finally {
      _syncing = false;
    }
  }

  Future<Json> _run(Json data, String operation, Json input) async {
    if (data['enabled'] != true) throw StateError('Extension disabled');
    final hosts = (data['hosts'] as List<dynamic>).cast<String>().toSet();
    final credential = await _secrets.readCredential(data);
    final account = StoreAccount.supported(data) && credential != null
        ? StoreAccount.parse(data, credential, allowedHosts)
        : null;
    final token = account == null ? credential : account.token;
    final steam =
        data['id'] == 'store-steam' && data['repository'] == 'bundled';
    if (account != null &&
        standardOnly &&
        account.purchases[input['id']]?['isAdult'] == true) {
      throw StateError('Content denied');
    }
    final result = await worker.invoke(
      script: data['source'] as String,
      operation: operation,
      input: {
        ...input,
        'standardOnly': standardOnly,
        if (steam) 'steamId': token?.split(':').first,
        if (isMetadataExportExtension(data))
          'records': parseMetadataExportRows(credential ?? '[]'),
        if (account != null) ...{
          'owned': account.redacted(standardOnly: standardOnly),
          'exportOnly': !account.hasSession,
        },
      },
      configured: credential != null,
      fetch: (uri, body) async {
        ProviderTransport.allow(uri, hosts);
        return _transport.read(
          uri,
          body: body,
          authorization: authorizationHeaderFor(
            data,
            uri,
            token,
            cookie: account?.cookie,
          ),
        );
      },
    );
    if (standardOnly && result['isAdult'] == true) {
      throw StateError('Content denied');
    }
    if (operation == 'download' && account != null) {
      if (result['id'] != input['id']) throw StateError('Invalid product');
      final product = account.purchases[input['id']];
      if (account.purchases.isNotEmpty && product == null) {
        throw StateError('No approved product');
      }
      if (product != null) {
        if (product['uploadId'] case final String uploadId) {
          final key = result['downloadKeyId'] as String?;
          if (result['uploadId'] != uploadId ||
              key == null ||
              !RegExp(r'^[1-9]\d{0,15}$').hasMatch(key)) {
            throw StateError('No authorized upload');
          }
          final uri = Uri.https('api.itch.io', '/uploads/$uploadId/download', {
            'download_key_id': key,
          });
          final url = await _transport.resolveDownload(
            uri,
            authorization: authorizationHeaderFor(
              data,
              uri,
              token,
              cookie: account.cookie,
            )!,
          );
          return {...product, 'url': url.toString(), 'type': 'https'};
        }
        return {...product, 'type': 'https'};
      }
      if (!account.hasSession) throw StateError('No approved product');
      if (data['id'] == 'store-itch') {
        final uploadId = result['uploadId'] as String?;
        final key = result['downloadKeyId'] as String?;
        if (uploadId == null ||
            key == null ||
            !RegExp(r'^[1-9]\d{0,15}$').hasMatch(uploadId) ||
            !RegExp(r'^[1-9]\d{0,15}$').hasMatch(key)) {
          throw StateError('No authorized upload');
        }
        final uri = Uri.https('api.itch.io', '/uploads/$uploadId/download', {
          'download_key_id': key,
        });
        final url = await _transport.resolveDownload(
          uri,
          authorization: authorizationHeaderFor(
            data,
            uri,
            token,
            cookie: account.cookie,
          )!,
        );
        return {
          'id': input['id'],
          'url': url.toString(),
          'sha256': null,
          'type': 'https',
          'liveDownload': true,
        };
      }
      if (result['type'] == 'resolve') {
        final resolveRaw = result['resolveUrl'] as String?;
        final authHost = data['authHost'] as String?;
        if (resolveRaw == null || authHost == null) {
          throw StateError('No supported download');
        }
        final resolveUri = Uri.parse(resolveRaw);
        ProviderTransport.allow(resolveUri, {authHost});
        validateResolveUri(
          data['id'] as String,
          input['id'] as String,
          resolveRaw,
          resolveUri,
          standardOnly: standardOnly,
        );
        final auth = authorizationHeaderFor(
          data,
          resolveUri,
          token,
          cookie: account.cookie,
        );
        if (auth == null) throw StateError('No authorization for download');
        final url = await _transport.resolveDownload(
          resolveUri,
          authorization: auth,
        );
        return {
          'id': input['id'],
          'url': url.toString(),
          'sha256': null,
          'type': 'https',
          'liveDownload': true,
        };
      }
      if (result['type'] == 'https' && result['url'] is String) {
        return {
          'id': input['id'],
          'url': result['url'] as String,
          'sha256': null,
          'type': 'https',
          'liveDownload': true,
        };
      }
      throw StateError('No supported download');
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
      final allowUnratedCatalog =
          data['repository'] == 'bundled' &&
          _generalCatalogStores.contains(data['id']);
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

  static const _generalCatalogStores = {
    'store-steam',
    'store-gog',
    'store-itch',
  };

  static String? checkedDownloadDigest(Json data, Json result) {
    final approved = StoreAccount.supported(data);
    final expectedHash = result['sha256'];
    final allowUnhashed = approved && result['liveDownload'] == true;
    if (!allowUnhashed && (expectedHash is! String || expectedHash.isEmpty)) {
      throw StateError('Missing product digest');
    }
    return expectedHash as String?;
  }

  static const _denpasoftQueryKeys = {
    'download_file',
    'order',
    'email',
    'key',
    'uid',
    'download_item',
    '_wpnonce',
  };

  static void validateResolveUri(
    String storeId,
    String productId,
    String raw,
    Uri uri, {
    bool standardOnly = true,
  }) {
    final beforeQuery = raw.split(RegExp(r'[?#]')).first;
    final lowerRaw = beforeQuery.toLowerCase();
    if (lowerRaw.contains('\\') ||
        lowerRaw.contains('%2e') ||
        lowerRaw.contains('%2f') ||
        lowerRaw.contains('%5c') ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
      throw StateError('Invalid download destination');
    }
    final schemeEnd = beforeQuery.indexOf('://');
    final rawPathStart = schemeEnd >= 0
        ? beforeQuery.indexOf('/', schemeEnd + 3)
        : beforeQuery.indexOf('/');
    final rawPath = rawPathStart >= 0
        ? beforeQuery.substring(rawPathStart)
        : '';
    final String decodedPath;
    try {
      decodedPath = Uri.decodeComponent(uri.path);
    } on ArgumentError {
      throw StateError('Invalid download destination');
    }
    if (rawPath.contains('//') ||
        rawPath.split('/').any((seg) => seg == '.' || seg == '..') ||
        decodedPath.contains('\\') ||
        decodedPath.contains('//') ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(decodedPath) ||
        decodedPath.split('/').any((seg) => seg == '.' || seg == '..')) {
      throw StateError('Invalid download destination');
    }
    final escapedId = RegExp.escape(productId);
    final queryAll = uri.queryParametersAll;
    final ok = switch (storeId) {
      'store-gog' =>
        queryAll.isEmpty &&
            RegExp(r'^/downloads/[a-zA-Z0-9/_.-]+$').hasMatch(uri.path),
      'store-dlsite' =>
        queryAll.isEmpty &&
            RegExp(
              (standardOnly
                      ? r'^/(?:home|books|soft|eng)'
                      : r'^/(?:home|maniax|pro|books|soft|eng|ecchi-eng)') +
                  r'/download/(?:split/)?=/product_id/' +
                  escapedId +
                  r'(?:\.html|\.part\d+\.exe|/[^/?#]+)?$',
            ).hasMatch(uri.path),
      'store-denpasoft' =>
        const {'/', '/my-account/downloads/'}.contains(decodedPath) &&
            queryAll['download_file']?.length == 1 &&
            queryAll['download_file']!.single == productId &&
            queryAll.keys.every(_denpasoftQueryKeys.contains),
      'store-mangagamer' =>
        queryAll.isEmpty &&
            RegExp(r'^/user/download/' + escapedId + r'(?:/[^/?#]+)?$')
                .hasMatch(uri.path),
      _ => false,
    };
    if (!ok) {
      throw StateError('Invalid download destination');
    }
  }

  Future<File> download(
    String id,
    String productId,
    Directory stage, {
    required String snapshot,
    bool Function()? cancelled,
  }) => _locked(id, () async {
    if (cancelled?.call() == true) throw StateError('Download cancelled');
    final data = await _load(id);
    if (data['kind'] != 'store') throw StateError('Store required');
    // Check the exact reviewed catalog under the same lock as credential
    // lookup and staging. A refresh can reuse a product ID for other bytes.
    if (snapshot.isEmpty || !await _catalogCache.exists(id)) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    final catalog = await _catalogCache.loadOrRefresh(
      data,
      false,
      1,
      run: (op, opInput) => _run(data, op, opInput),
      requireProduct: productId,
    );
    final product = catalog['selected'] as Json;
    if (catalog['snapshot'] != snapshot || product['canDownload'] == false) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    if (standardOnly && product['isAdult'] != false) {
      throw StateError('Content denied');
    }
    final result = await _run(data, 'download', {
      'id': productId,
      if (product.containsKey('catalogPage')) 'page': product['catalogPage'],
    });
    if (result['type'] == 'steamDepot' && result['id'] == productId) {
      final depot = steamDepot;
      if (depot == null ||
          data['id'] != 'store-steam' ||
          data['repository'] != 'bundled') {
        throw StateError('No supported download');
      }
      final credential = await _secrets.readCredential(data);
      if (credential == null) throw StateError('Store unavailable');
      final parts = credential.split(':');
      if (parts.length != 2) throw StateError('Invalid store credential');
      return depot.download(
        appId: productId,
        username: parts[0],
        token: parts[1],
        stage: stage,
        cancelled: cancelled,
      );
    }
    if (result['type'] != 'https' || result['id'] != productId) {
      throw StateError('No supported download');
    }
    final uri = Uri.parse(result['url'] as String);
    final approved = StoreAccount.supported(data);
    final expectedHash = checkedDownloadDigest(data, result);
    ProviderTransport.allow(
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
              await _secrets.readCredential(data),
            ),
      cancelled: cancelled,
    );
  });
}
