import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../domain/manifest.dart';
import '../domain/types.dart';
import 'secret_store.dart';

const maxThirdPartyRepositories = 32;
const maxRepositoryHosts = 32;
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Validates and canonicalizes an external HTTPS `.../index.json` repository URL.
String validateRepositoryUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed == 'bundled' ||
      trimmed.length > 2048 ||
      _controlChars.hasMatch(trimmed) ||
      trimmed.contains(r'\') ||
      trimmed.toLowerCase().contains('%5c')) {
    throw const FormatException('Invalid extension repository URL');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.hasPort && uri.port != 443) ||
      !uri.path.endsWith('/index.json')) {
    throw const FormatException('Invalid extension repository URL');
  }
  final host = uri.host.toLowerCase();
  final canonical = Uri(
    scheme: 'https',
    host: host,
    port: 443,
    path: uri.path,
  );
  validateAllowedHttpsOrigin(canonical, {host});
  return Uri(scheme: 'https', host: host, path: uri.path).toString();
}

/// Validates, lowercases, deduplicates, and sorts approved HTTPS hostnames.
List<String> validateApprovedHosts(Iterable<String> rawHosts) {
  final normalized = <String>{};
  for (final raw in rawHosts) {
    final host = raw.trim().toLowerCase();
    if (host.isEmpty ||
        host.length > 255 ||
        _controlChars.hasMatch(host)) {
      throw const FormatException('Invalid approved host');
    }
    validateAllowedHttpsOrigin(Uri.https(host, ''), {host});
    normalized.add(host);
  }
  if (normalized.length > maxRepositoryHosts) {
    throw const FormatException('Too many approved hosts');
  }
  final sorted = normalized.toList()..sort();
  return sorted;
}

/// Non-secret metadata for a third-party repository added via Admin Settings.
final class ThirdPartyRepositoryRecord {
  const ThirdPartyRepositoryRecord({
    required this.url,
    required this.hosts,
  });

  final String url;
  final List<String> hosts;

  factory ThirdPartyRepositoryRecord.fromJson(Json json) {
    final rawUrl = json['url'];
    final rawHosts = json['hosts'];
    if (rawUrl is! String ||
        rawHosts is! List<dynamic> ||
        !rawHosts.every((item) => item is String)) {
      throw const FormatException('Invalid repository record');
    }
    return ThirdPartyRepositoryRecord(
      url: validateRepositoryUrl(rawUrl),
      hosts: validateApprovedHosts(rawHosts.cast<String>()),
    );
  }

  Json toJson() => {'url': url, 'hosts': hosts};
}

/// Atomic persistence for UI-managed third-party extension repositories in
/// `<EXTENSION_ROOT>/repositories.json`.
final class ExtensionRepositoryRegistry {
  ExtensionRepositoryRegistry(this._secrets);

  final ExtensionSecretStore _secrets;

  File get _file => File(path.join(_secrets.root.path, 'repositories.json'));

  Future<List<ThirdPartyRepositoryRecord>> list() async {
    final file = _file;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return const [];
    if (type != FileSystemEntityType.file) {
      throw StateError('Invalid extension repository registry');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded['repositories'] is! List<dynamic>) {
      throw StateError('Invalid extension repository registry');
    }
    final rows = decoded['repositories'] as List<dynamic>;
    if (rows.length > maxThirdPartyRepositories) {
      throw StateError('Invalid extension repository registry');
    }
    final records = <ThirdPartyRepositoryRecord>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw StateError('Invalid extension repository registry');
      }
      final record = ThirdPartyRepositoryRecord.fromJson(row);
      if (!seen.add(record.url)) {
        throw StateError('Invalid extension repository registry');
      }
      records.add(record);
    }
    return records;
  }

  Future<void> add(ThirdPartyRepositoryRecord record) async {
    final normalized = ThirdPartyRepositoryRecord(
      url: validateRepositoryUrl(record.url),
      hosts: validateApprovedHosts(record.hosts),
    );
    final current = await list();
    if (current.any((item) => item.url == normalized.url)) {
      throw const FormatException('repository_already_exists');
    }
    if (current.length >= maxThirdPartyRepositories) {
      throw const FormatException('Repository limit reached');
    }
    await _secrets.persistJson(_file, {
      'repositories': [
        for (final item in current) item.toJson(),
        normalized.toJson(),
      ],
    });
  }

  Future<void> remove(String url) async {
    final normalized = validateRepositoryUrl(url);
    final file = _file;
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw const FormatException('Repository not found');
    }
    if (type != FileSystemEntityType.file) {
      throw StateError('Invalid extension repository registry');
    }
    final current = await list();
    final remaining = current.where((item) => item.url != normalized).toList();
    if (remaining.length == current.length) {
      throw const FormatException('Repository not found');
    }
    if (remaining.isEmpty) {
      await file.delete();
    } else {
      await _secrets.persistJson(file, {
        'repositories': [for (final item in remaining) item.toJson()],
      });
    }
  }
}
