import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import 'steam_credential.dart';
import 'types.dart';

final extensionIdPattern = RegExp(r'^(metadata|store)-[a-z][a-z0-9-]{0,53}$');
final _allowedHostPattern = RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}$');
final _semanticVersionPattern = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$');

/// Compares two `major.minor.patch` strings, returning `< 0`, `0`, or `> 0`.
/// Returns `null` when either input is not a canonical three-part version.
int? compareSemanticVersions(String? left, String? right) {
  if (left == null || right == null) return null;
  final leftMatch = _semanticVersionPattern.firstMatch(left);
  final rightMatch = _semanticVersionPattern.firstMatch(right);
  if (leftMatch == null || rightMatch == null) return null;
  for (var group = 1; group <= 3; group++) {
    final difference =
        int.parse(leftMatch.group(group)!) -
        int.parse(rightMatch.group(group)!);
    if (difference != 0) return difference;
  }
  return 0;
}

/// Returns true when [version] is unparseable or strictly older than [minimum].
bool isVersionOlderThan(String? version, String minimum) {
  final comparison = compareSemanticVersions(version, minimum);
  return comparison == null || comparison < 0;
}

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
      !_semanticVersionPattern.hasMatch(row['version'] as String) ||
      !sha256HexPattern.hasMatch(row['sha256'] as String) ||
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

String? authorizationHeaderFor(Json data, Uri uri, String? value) {
  if (data['authHost'] != uri.host || value == null) return null;
  final id = data['id'];
  if (id == 'store-steam' && data['repository'] == 'bundled') {
    final apiKey = SteamCredential.tryParseApiKey(value);
    return apiKey == null ? null : 'Steam $apiKey';
  }
  return id == 'metadata-vndb' && data['repository'] == 'bundled'
      ? 'Token $value'
      : 'Bearer $value';
}
