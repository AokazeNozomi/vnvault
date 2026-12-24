import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'runner.dart';
import 'transport.dart';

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
    return {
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
    return raw;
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
          data.remove('source');
          data['configured'] =
              await _file(name, 'secret').exists() && secretKey != null;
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

  Future<void> install(String url, String id) => _locked(id, () async {
    final file = _file(id, 'json');
    final index = await repository(url);
    final metadata = (index['extensions'] as List<Json>).singleWhere(
      (entry) => entry['id'] == id,
    );
    final source = await _fetch(url, 'sources/$id.js');
    if (sha256.convert(utf8.encode(source)).toString() != metadata['sha256']) {
      throw StateError('Extension digest mismatch');
    }
    var enabled = true;
    if (await file.exists()) {
      final old = await _load(id);
      if (old['repository'] != url || old['authHost'] != metadata['authHost']) {
        throw StateError(
          'Remove the previous installation before changing trust',
        );
      }
      enabled = old['enabled'] as bool;
    }
    await _persist(file, {...metadata, 'source': source, 'enabled': enabled});
  });

  Future<void> configure(String id, String action) => _locked(id, () async {
    final file = _file(id, 'json');
    if (action == 'remove') {
      final secret = _file(id, 'secret');
      await _clearCache(id);
      if (await secret.exists()) await secret.delete();
      if (await file.exists()) await file.delete();
      return;
    }
    if (action != 'enable' && action != 'disable') {
      throw const FormatException('Unknown action');
    }
    await _persist(file, {...await _load(id), 'enabled': action == 'enable'});
  });

  static final _cipher = AesGcm.with256bits();

  List<int> _context(Json data) => utf8.encode(
    jsonEncode([data['id'], data['repository'], data['authHost']]),
  );

  Future<void> setCredential(String id, String credential) =>
      _locked(id, () async {
        final file = _file(id, 'secret');
        if (credential.isEmpty) {
          await _clearCache(id);
          if (await file.exists()) await file.delete();
          return;
        }
        final data = await _load(id);
        if (secretKey == null) throw StateError('No extension secret key');
        if (_isPurchaseExport(data)) {
          _purchases(credential);
        } else if (data['authHost'] == null ||
            !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(credential) ||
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

  bool _isPurchaseExport(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'store' &&
      data['authHost'] == null;

  List<Json> _purchases(String credential) {
    try {
      if (credential.length > 262144) throw const FormatException();
      final rows = (jsonDecode(credential) as List<dynamic>).cast<Json>();
      final ids = <String>{};
      for (final row in rows) {
        final id = row['id'] as String;
        if (id.isEmpty ||
            !ids.add(id) ||
            row['title'] is! String ||
            row['isAdult'] is! bool ||
            !_hash.hasMatch(row['sha256'] as String)) {
          throw const FormatException();
        }
        ProviderTransport.allow(Uri.parse(row['url'] as String), allowedHosts);
      }
      return rows
          .where((row) => !standardOnly || row['isAdult'] == false)
          .toList();
    } on Object {
      throw const FormatException('Invalid purchase export or unapproved host');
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

  Future<String?> _authorization(Json data, Uri uri) async {
    if (data['authHost'] != uri.host) return null;
    final value = await _credential(data);
    if (value == null) return null;
    final id = data['id'];
    if (id == 'store-steam' && data['repository'] == 'bundled') {
      return 'Steam ${value.split(':').last}';
    }
    return id == 'metadata-vndb' ? 'Token $value' : 'Bearer $value';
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
  Future<Json> _storeCatalog(Json data, bool refresh, Object page) async {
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
      jsonEncode(['catalog', _context(data), data['sha256'], standardOnly]),
    );
    final Json catalog;
    final List<int> sealed;
    if (refresh) {
      final products = <String, Json>{};
      var size = 0;
      for (var cursor = 1; ; cursor++) {
        final response = await _run(data, 'sync', {'page': cursor});
        final batch = (response['items'] as List<dynamic>).cast<Json>();
        final previous = products.length;
        for (final item in batch) {
          final key = item['id'] as String;
          size += utf8.encode(jsonEncode(item)).length;
          if (size > ExtensionWorker.maxBytes ||
              key.isEmpty ||
              item['title'] is! String ||
              products.length >= 10000) {
            throw StateError('Invalid or oversized catalog');
          }
          products[key] = item;
        }
        if (response['more'] == false) break;
        if (response['more'] != true ||
            cursor >= 100 ||
            previous == products.length) {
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
    return {
      'items': rows.skip((page - 1) * 100).take(100).toList(),
      'more': rows.length > page * 100,
      'syncedAt': catalog['syncedAt'],
      'snapshot': sha256.convert(sealed).toString(),
    };
  }

  Future<Json> _run(Json data, String operation, Json input) async {
    if (data['enabled'] != true) throw StateError('Extension disabled');
    final hosts = (data['hosts'] as List<dynamic>).cast<String>().toSet();
    final owned = _isPurchaseExport(data)
        ? _purchases(await _credential(data) ?? '[]')
        : <Json>[];
    final steamId =
        data['id'] == 'store-steam' && data['repository'] == 'bundled'
        ? (await _credential(data))?.split(':').first
        : null;
    final result = await worker.invoke(
      script: data['source'] as String,
      operation: operation,
      input: {
        ...input,
        'standardOnly': standardOnly,
        'steamId': ?steamId,
        if (_isPurchaseExport(data))
          'owned': [
            for (final row in owned)
              {
                'id': row['id'],
                'title': row['title'],
                'isAdult': row['isAdult'],
              },
          ],
      },
      configured:
          secretKey != null &&
          await _file(data['id'] as String, 'secret').exists(),
      fetch: (uri, body) async {
        ProviderTransport.allow(uri, hosts);
        return _transport.read(
          uri,
          body: body,
          authorization: await _authorization(data, uri),
        );
      },
    );
    if (standardOnly && result['isAdult'] == true) {
      throw StateError('Content denied');
    }
    if (operation == 'download' && _isPurchaseExport(data)) {
      if (result['id'] != input['id']) throw StateError('Invalid product');
      final product = owned.singleWhere((row) => row['id'] == input['id']);
      return {...product, 'type': 'https'};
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
  }) => _locked(id, () async {
    final data = await _load(id);
    if (data['kind'] != 'store') throw StateError('Store required');
    // Check the exact reviewed catalog under the same lock as credential
    // lookup and staging. A refresh can reuse a product ID for other bytes.
    if (snapshot.isEmpty ||
        !await _file(id, 'purchases').exists() ||
        (await _storeCatalog(data, false, 1))['snapshot'] != snapshot) {
      throw StateError('Catalog changed. Review purchases again.');
    }
    final result = await _run(data, 'download', {'id': productId});
    if (result['type'] != 'https' || result['id'] != productId) {
      throw StateError('No supported download');
    }
    final uri = Uri.parse(result['url'] as String);
    ProviderTransport.allow(
      uri,
      _isPurchaseExport(data)
          ? allowedHosts
          : (data['hosts'] as List<dynamic>).cast<String>().toSet(),
    );
    return _transport.download(
      uri,
      result['sha256'] as String,
      stage,
      authorization: await _authorization(data, uri),
    );
  });
}
