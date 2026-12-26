import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import 'runner.dart';
import 'steam_credential.dart';

final extensionIdPattern = RegExp(r'^(metadata|store)-[a-z][a-z0-9-]{0,53}$');
final extensionDigestPattern = sha256HexPattern;
final _allowedHostPattern = RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}$');

/// Pure HTTPS origin allowlist check (no `dart:io`).
/// Rejects IPv4/IPv6 literals because TLDs must match `[a-z]{2,63}`.
void validateAllowedHttpsOrigin(Uri uri, Set<String> hosts) {
  if (uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      !hosts.contains(uri.host) ||
      !_allowedHostPattern.hasMatch(uri.host)) {
    throw const FormatException('Origin denied');
  }
}

Json parseExtensionManifest(
  Json row,
  String url, {
  required Set<String> repositories,
  required Set<String> allowedHosts,
}) {
  final id = row['id'] as String;
  final kind = row['kind'] as String;
  final hosts = (row['hosts'] as List<dynamic>).cast<String>().toSet();
  final authHost = row['authHost'] as String?;
  if (!extensionIdPattern.hasMatch(id) ||
      !{'metadata', 'store'}.contains(kind) ||
      !id.startsWith('$kind-') ||
      (row['name'] as String).length > 100 ||
      !RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$')
          .hasMatch(row['version'] as String) ||
      !extensionDigestPattern.hasMatch(row['sha256'] as String) ||
      row['isAdult'] is! bool ||
      hosts.length > 16 ||
      (authHost != null && !hosts.contains(authHost)) ||
      url != 'bundled' &&
          (!repositories.contains(url) || !allowedHosts.containsAll(hosts))) {
    throw const FormatException('Invalid or disallowed manifest');
  }
  for (final host in hosts) {
    validateAllowedHttpsOrigin(Uri.https(host, ''), {host});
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

bool isMetadataExportExtension(Json data) =>
    data['repository'] == 'bundled' &&
    data['kind'] == 'metadata' &&
    data['authHost'] == null &&
    (data['hosts'] as List<dynamic>).isEmpty;

List<dynamic> parseMetadataExportRows(String credential) {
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

final cookiePattern = RegExp(r'^[\x21-\x7e ]{1,8192}$');

String? authorizationHeaderFor(
  Json data,
  Uri uri,
  String? value, {
  String? cookie,
}) {
  if (data['authHost'] != uri.host) return null;
  if (cookie != null) {
    final trimmed = cookie.trim();
    if (trimmed.isEmpty || !cookiePattern.hasMatch(cookie)) return null;
    return 'Cookie $trimmed';
  }
  if (value == null) return null;
  final id = data['id'];
  if (id == 'store-steam' && data['repository'] == 'bundled') {
    final apiKey = SteamCredential.tryParseApiKey(value);
    return apiKey == null ? null : 'Steam $apiKey';
  }
  if (data['kind'] == 'store' && value.trimLeft().startsWith('{')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Json && decoded['cookie'] is String) {
        final rawCookie = decoded['cookie'] as String;
        final trimmed = rawCookie.trim();
        if (trimmed.isEmpty || !cookiePattern.hasMatch(rawCookie)) {
          return null;
        }
        return 'Cookie $trimmed';
      }
    } on FormatException {
      return null;
    }
  }
  return id == 'metadata-vndb' && data['repository'] == 'bundled'
      ? 'Token $value'
      : 'Bearer $value';
}
