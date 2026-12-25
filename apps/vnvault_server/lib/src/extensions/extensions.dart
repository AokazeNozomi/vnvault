import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'runner.dart';
import 'store_account.dart';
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
    ProviderTransport? transport,
  }) : _transport = transport ?? ProviderTransport();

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
    );
  }

  final Directory root, bundled;
  final ExtensionWorker worker;
  final ProviderTransport _transport;
  final Set<String> repositories, allowedHosts;
  final bool standardOnly;
  final SecretKey? secretKey;

  static final _id = RegExp(r'^(metadata|store)-[a-z][a-z0-9-]{0,53}$');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  final _busy = <String>{};

  File _file(String id, String suffix) {
    if (!_id.hasMatch(id)) throw const FormatException('Invalid extension ID');
    return File(p.join(root.path, '$id.$suffix'));
  }

  Future<void> _persist(File file, Json data) async {
    await root.create(recursive: true);
    final temp = await root.createTemp('write-');
    final staged = File(p.join(temp.path, 'metadata'));
    try {
      await staged.writeAsString(jsonEncode(data), flush: true);
      await staged.rename(file.path);
    } finally {
      if (await staged.exists()) await staged.delete();
      await temp.delete();
    }
  }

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

  Json _manifest(Json row, String url) {
    final id = row['id'] as String;
    final kind = row['kind'] as String;
    final hosts = (row['hosts'] as List<dynamic>).cast<String>().toSet();
    final authHost = row['authHost'] as String?;
    if (!_id.hasMatch(id) ||
        !{'metadata', 'store'}.contains(kind) ||
        !id.startsWith('$kind-') ||
        (row['name'] as String).length > 100 ||
        !RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$')
            .hasMatch(row['version'] as String) ||
        !_hash.hasMatch(row['sha256'] as String) ||
        row['isAdult'] is! bool ||
        hosts.length > 16 ||
        (authHost != null && !hosts.contains(authHost)) ||
        url != 'bundled' &&
            (!repositories.contains(url) || !allowedHosts.containsAll(hosts))) {
      throw const FormatException('Invalid or disallowed manifest');
    }
    for (final host in hosts) {
      ProviderTransport.allow(Uri.https(host, ''), {host});
    }
    final metadata = <String, dynamic>{
      for (final key in [
        'id',
        'name',
        'kind',
        'version',
        'sha256',
        'isAdult',
        'hosts',
        'authHost',
      ])
        key: row[key],
      'repository': url,
    };
    // Bind the review to the normalized identity, permissions and source.
    // Repositories cannot supply or override their own approval digest.
    metadata['approval'] = sha256
        .convert(utf8.encode(jsonEncode(metadata)))
        .toString();
    return metadata;
  }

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
    final raw = jsonDecode(await _file(id, 'json').readAsString()) as Json;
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

  Future<void> _saveInstallation(File file, Json data) {
    final random = Random.secure();
    return _persist(file, {
      ...data,
      'generation': base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      ),
    });
  }

  // A reviewed manifest alone cannot distinguish two installs of the same
  // release. Include the server-generated generation and encrypted credential
  // bytes, which change even when the same value is entered twice. Keep this
  // marker separate from the stable authenticated data for stored secrets.
  Future<({String revision, bool configured})> _review(Json data) async {
    final file = _file(data['id'] as String, 'secret');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    final digest = switch (type) {
      FileSystemEntityType.notFound => null,
      FileSystemEntityType.file =>
        (await sha256.bind(file.openRead()).first).toString(),
      _ => throw StateError('Invalid extension credential file'),
    };
    final revision = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              data['approval'],
              data['generation'],
              data['enabled'],
              digest,
            ]),
          ),
        )
        .toString();
    return (
      revision: revision,
      configured: digest != null && secretKey != null,
    );
  }

  Future<Json> catalog() async {
    final rows = <Json>[];
    if (await root.exists()) {
      await for (final entry in root.list(followLinks: false)) {
        final name = p.basenameWithoutExtension(entry.path);
        if (entry is! File ||
            p.extension(entry.path) != '.json' ||
            !_id.hasMatch(name)) {
          continue;
        }
        try {
          final data = await _load(name);
          final review = await _review(data);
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
                  (await _credential(data))!,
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
    final file = _file(id, 'json');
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
          expectedRevision != (await _review(old)).revision) {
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
    await _saveInstallation(file, {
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
        !await _file(id, 'json').exists()) {
      throw ExtensionReviewChanged();
    }
    final data = await _load(id);
    if ((expectedApproval != null || expectedRevision != null) &&
        (data['approval'] != expectedApproval ||
            expectedRevision != (await _review(data)).revision)) {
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
    final file = _file(id, 'json');
    if (action == 'remove') {
      // An operator can still purge corrupt or policy-hidden files locally.
      // Remote administration always supplies a nonempty approval.
      if (expectedApproval != null || expectedRevision != null) {
        await _reviewed(id, expectedApproval, expectedRevision);
      }
      final secret = _file(id, 'secret');
      await _clearCache(id);
      if (await secret.exists()) await secret.delete();
      if (await file.exists()) await file.delete();
      return;
    }
    if (action != 'enable' && action != 'disable') {
      throw const FormatException('Unknown action');
    }
    final data = await _reviewed(id, expectedApproval, expectedRevision);
    await _saveInstallation(file, {...data, 'enabled': action == 'enable'});
  });

  static final _cipher = AesGcm.with256bits();

  List<int> _context(Json data) => utf8.encode(
    jsonEncode([data['id'], data['repository'], data['authHost']]),
  );

  Future<void> setCredential(
    String id,
    String credential, {
    String? expectedApproval,
    String? expectedRevision,
  }) => _locked(id, () async {
    final data = await _reviewed(id, expectedApproval, expectedRevision);
    final file = _file(id, 'secret');
    if (credential.isEmpty) {
      // A save followed by a clear must not restore an older empty revision.
      await _saveInstallation(_file(id, 'json'), data);
      await _clearCache(id);
      if (await file.exists()) await file.delete();
      return;
    }
    if (secretKey == null) throw StateError('No extension secret key');
    if (_metadataExport(data)) {
      final rows = _metadataRows(credential);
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
          (account.token == null || account.purchases.isNotEmpty)) {
        throw StateError('Update the store extension first');
      }
    } else if (data['authHost'] == null ||
        !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(credential) ||
        data['repository'] == 'bundled' &&
            id == 'store-steam' &&
            !RegExp(r'^\d{17}:[a-zA-Z0-9]+$').hasMatch(credential)) {
      throw StateError('Credential unavailable');
    }
    final box = await _cipher.encrypt(
      utf8.encode(credential),
      secretKey: secretKey!,
      aad: _context(data),
    );
    await _clearCache(id);
    await _persist(file, {'value': base64Encode(box.concatenation())});
  });

  bool _metadataExport(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'metadata' &&
      data['authHost'] == null &&
      (data['hosts'] as List<dynamic>).isEmpty;

  List<dynamic> _metadataRows(String credential) {
    try {
      if (utf8.encode(credential).length > 262144) {
        throw const FormatException();
      }
      final rows = jsonDecode(credential) as List<dynamic>;
      if (rows.length > 5000 || !rows.every((row) => row is Json)) {
        throw const FormatException();
      }
      return rows;
    } on Object {
      throw const FormatException('Invalid metadata export');
    }
  }

  Future<String?> _credential(Json data) async {
    final id = data['id'] as String;
    final file = _file(id, 'secret');
    if (!await file.exists()) return null;
    if (secretKey == null) throw StateError('No secret key');
    final encrypted = jsonDecode(await file.readAsString()) as Json;
    final box = SecretBox.fromConcatenation(
      base64Decode(encrypted['value'] as String),
      nonceLength: 12,
      macLength: 16,
    );
    return utf8.decode(
      await _cipher.decrypt(box, secretKey: secretKey!, aad: _context(data)),
    );
  }

  String? _authorization(Json data, Uri uri, String? value) {
    if (data['authHost'] != uri.host) return null;
    if (value == null) return null;
    final id = data['id'];
    if (id == 'store-steam' && data['repository'] == 'bundled') {
      return 'Steam ${value.split(':').last}';
    }
    return id == 'metadata-vndb' && data['repository'] == 'bundled'
        ? 'Token $value'
        : 'Bearer $value';
  }

  Future<Json> invoke(String id, String operation, Json input) =>
      _locked(id, () async {
        if (operation == 'download') {
          throw const FormatException('Use the dedicated download method');
        }
        final data = await _load(id);
        if (data['kind'] == 'store' &&
            {'cached', 'refresh'}.contains(operation)) {
          return _storeCatalog(
            data,
            operation == 'refresh',
            (input['page'] as int?) ?? 1,
          );
        }
        return _run(data, operation, input);
      });

  Future<void> _clearCache(String id) async {
    final cache = _file(id, 'purchases');
    if (await cache.exists()) {
      await cache.delete();
    }
  }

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

  // Bind each cache to a specific provider, its current package, and policy.
  // Never publish a partial sync or serve a snapshot for revoked credentials.
  Future<Json> _storeCatalog(
    Json data,
    bool refresh,
    Object page, {
    String? requireProduct,
  }) async {
    final id = data['id'] as String;
    if (page is! int ||
        page < 1 ||
        page > 100 ||
        data['enabled'] != true ||
        secretKey == null ||
        await _credential(data) == null) {
      throw StateError('Store unavailable');
    }
    final cache = _file(id, 'purchases');
    final context = utf8.encode(
      jsonEncode(['catalog', _context(data), data['approval'], standardOnly]),
    );
    final Json catalog;
    final List<int> sealed;
    if (refresh) {
      final products = <String, Json>{};
      var size = 0;
      for (var cursor = 1; ; cursor++) {
        final response = await _run(data, 'sync', {
          'page': cursor,
          'bulk': true,
        });
        final batch = (response['items'] as List<dynamic>).cast<Json>();
        final previous = products.length;
        for (final item in batch) {
          final key = item['id'] as String;
          size += utf8.encode(jsonEncode(item)).length;
          if (size > ExtensionWorker.maxBytes ||
              key.trim().isEmpty ||
              (item['title'] as String).trim().isEmpty ||
              (products.length >= 10000 && !products.containsKey(key))) {
            throw StateError('Invalid or oversized catalog');
          }
          products[key] = item;
        }
        if (response['more'] == false) break;
        // itch.io permits multiple keys per game and paginates until an
        // empty page. A short or duplicate-only page can precede new keys.
        final ownedKeys = data['repository'] == 'bundled' && id == 'store-itch';
        final filteredPage =
            data['repository'] == 'bundled' &&
            id == 'store-gog' &&
            standardOnly &&
            batch.isEmpty;
        if (response['more'] != true ||
            cursor >= (ownedKeys ? 101 : 100) ||
            (!ownedKeys && !filteredPage && previous == products.length)) {
          throw StateError('Incomplete catalog');
        }
      }
      catalog = {
        'items': products.values.toList(),
        'syncedAt': DateTime.now().toUtc().toIso8601String(),
      };
      final encrypted = await _cipher.encrypt(
        utf8.encode(jsonEncode(catalog)),
        secretKey: secretKey!,
        aad: context,
      );
      sealed = encrypted.concatenation();
      await _persist(cache, {'value': base64Encode(sealed)});
    } else {
      final value = jsonDecode(await cache.readAsString()) as Json;
      sealed = base64Decode(value['value'] as String);
      final box = SecretBox.fromConcatenation(
        sealed,
        nonceLength: 12,
        macLength: 16,
      );
      final bytes = await _cipher.decrypt(
        box,
        secretKey: secretKey!,
        aad: context,
      );
      catalog = jsonDecode(utf8.decode(bytes)) as Json;
    }
    final rows = catalog['items'] as List<dynamic>;
    final selected = requireProduct == null
        ? null
        : rows.cast<Json>().singleWhere((row) => row['id'] == requireProduct);
    return {
      'selected': ?selected,
      'items': rows.skip((page - 1) * 100).take(100).toList(),
      'more': rows.length > page * 100,
      'syncedAt': catalog['syncedAt'],
      'snapshot': sha256.convert(sealed).toString(),
    };
  }

  Future<Json> _run(Json data, String operation, Json input) async {
    if (data['enabled'] != true) throw StateError('Extension disabled');
    final hosts = (data['hosts'] as List<dynamic>).cast<String>().toSet();
    final credential = await _credential(data);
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
        if (_metadataExport(data)) 'records': _metadataRows(credential ?? '[]'),
        if (account != null) ...{
          'owned': account.redacted(standardOnly: standardOnly),
          'exportOnly': token == null,
        },
      },
      configured: credential != null,
      fetch: (uri, body) async {
        ProviderTransport.allow(uri, hosts);
        return _transport.read(
          uri,
          body: body,
          authorization: _authorization(data, uri, token),
        );
      },
    );
    if (standardOnly && result['isAdult'] == true) {
      throw StateError('Content denied');
    }
    if (operation == 'download' && account != null) {
      if (result['id'] != input['id']) throw StateError('Invalid product');
      final product = account.purchases[input['id']];
      if (product == null) throw StateError('No approved product');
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
          authorization: _authorization(data, uri, token)!,
        );
        return {...product, 'url': url.toString(), 'type': 'https'};
      }
      return {...product, 'type': 'https'};
    }
    if (account != null &&
        account.token != null &&
        (operation == 'sync' || operation == 'catalog')) {
      for (final row in (result['items'] as List<dynamic>).cast<Json>()) {
        final product = account.purchases[row['id']];
        if (product?['isAdult'] == true) row['isAdult'] = true;
        row['canDownload'] = product != null;
      }
    }
    if (result['items'] case final List<dynamic> rows when standardOnly) {
      rows.removeWhere((row) => row is! Json || row['isAdult'] == true);
    }
    return result;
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
    if (snapshot.isEmpty || !await _file(id, 'purchases').exists()) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    final catalog = await _storeCatalog(
      data,
      false,
      1,
      requireProduct: productId,
    );
    final product = catalog['selected'] as Json;
    if (catalog['snapshot'] != snapshot || product['canDownload'] == false) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    final result = await _run(data, 'download', {
      'id': productId,
      if (product.containsKey('catalogPage')) 'page': product['catalogPage'],
    });
    if (result['type'] != 'https' || result['id'] != productId) {
      throw StateError('No supported download');
    }
    final uri = Uri.parse(result['url'] as String);
    final approved = StoreAccount.supported(data);
    ProviderTransport.allow(
      uri,
      approved
          ? allowedHosts
          : (data['hosts'] as List<dynamic>).cast<String>().toSet(),
    );
    if (cancelled?.call() == true) throw StateError('Download cancelled');
    return _transport.download(
      uri,
      result['sha256'] as String,
      stage,
      authorization: approved
          ? null
          : _authorization(data, uri, await _credential(data)),
      cancelled: cancelled,
    );
  });
}
