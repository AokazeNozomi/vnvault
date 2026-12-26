/// Pure, web-safe validation helpers shared across client, admin and server.
library;

import 'dart:convert';

final _invalidNameChars = RegExp(r'[\x00-\x1f\\/:*?"<>|]');
final _reservedWindowsName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);

/// Matches a valid VNDB identifier (`v1` .. `v9999999999`).
final validVndbId = RegExp(r'^v[1-9][0-9]{0,9}$');

/// Matches a lowercase hexadecimal SHA-256 digest.
final sha256HexPattern = RegExp(r'^[0-9a-f]{64}$');

/// Returns true when [value] is a 64-character lowercase hexadecimal SHA-256 digest.
bool isSha256Hex(String value) => sha256HexPattern.hasMatch(value);

/// Returns true when [name] is a safe single path segment on Windows, macOS and Linux.
bool isPortableName(String name, {int maxLength = 255}) =>
    name.isNotEmpty &&
    name.length <= maxLength &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !_invalidNameChars.hasMatch(name) &&
    !_reservedWindowsName.hasMatch(name);

/// Parses and validates Playnite import rows (`[{"folder": ..., "vndbId": ...}]`).
///
/// Accepts either a JSON-encoded [String] or an already-decoded [List].
/// Rejects conflicting duplicate folders, traversal segments, colons and
/// invalid VNDB IDs. When [allowEmpty] is false, an empty list throws
/// [FormatException].
List<Map<String, String>> parsePlayniteMatches(
  Object? input, {
  bool allowEmpty = false,
  int maxEntries = 2000,
}) {
  final decoded = input is String ? jsonDecode(input) : input;
  if (decoded is! List<dynamic> ||
      (!allowEmpty && decoded.isEmpty) ||
      decoded.length > maxEntries) {
    throw const FormatException('Invalid Playnite matches');
  }
  final ids = <String, String>{};
  final result = <Map<String, String>>[];
  for (final item in decoded) {
    if (item is! Map) {
      throw const FormatException('Invalid Playnite match entry');
    }
    final rawFolder = item['folder'];
    final vndbId = item['vndbId'];
    if (rawFolder is! String ||
        rawFolder.trim().isEmpty ||
        vndbId is! String ||
        !validVndbId.hasMatch(vndbId)) {
      throw const FormatException('Invalid Playnite match entry');
    }
    final folder = rawFolder.replaceAll(r'\', '/');
    if (folder.contains(':') ||
        folder
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        (ids[folder] ?? vndbId) != vndbId) {
      throw const FormatException('Ambiguous library folder');
    }
    if (!ids.containsKey(folder)) {
      ids[folder] = vndbId;
      result.add({'folder': folder, 'vndbId': vndbId});
    }
  }
  return result;
}

/// Validates an HTTP(S) origin URI.
///
/// Accepts only `https` or loopback `http` (`127.0.0.1`, `::1`, `localhost`)
/// with a non-empty host and no userInfo, query parameters or fragment.
Uri validateSecureOrigin(Uri uri) {
  const local = {'127.0.0.1', '::1', 'localhost'};
  if (uri.host.isEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      uri.userInfo.isNotEmpty ||
      !(uri.scheme == 'https' ||
          uri.scheme == 'http' && local.contains(uri.host))) {
    throw const FormatException('A secure web origin is required');
  }
  return uri;
}

/// Returns true if any two relative paths collide case-insensitively or if one
/// path is a directory ancestor of another.
bool hasCaseInsensitivePathCollision(Iterable<String> paths) {
  final seen = <String>{};
  final parents = <String>{};
  for (final raw in paths) {
    final key = raw.replaceAll(r'\', '/').toLowerCase();
    if (!seen.add(key) || parents.contains(key)) return true;
    for (var i = key.indexOf('/'); i >= 0; i = key.indexOf('/', i + 1)) {
      final prefix = key.substring(0, i);
      if (seen.contains(prefix)) return true;
      parents.add(prefix);
    }
  }
  return false;
}
