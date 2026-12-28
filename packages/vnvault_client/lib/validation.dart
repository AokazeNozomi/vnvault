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

/// Fixed, non-secret download failure reasons safe to expose over RPC and in
/// job history without leaking paths, provider payloads, or credentials.
enum DownloadFailureReason {
  steamSessionRequired('steam_session_required'),
  steamAppUnavailable('steam_app_unavailable'),
  storeSessionExpired('store_session_expired'),
  twoFactorInvalid('two_factor_invalid'),
  twoFactorExpired('two_factor_expired'),
  dlsiteChallengeRequired('dlsite_challenge_required'),
  contentDenied('content_denied'),
  quotaExceeded('quota_exceeded'),
  timeout('timeout'),
  failed('failed');

  const DownloadFailureReason(this.code);
  final String code;

  static DownloadFailureReason? fromCode(String? code) {
    if (code == null) return null;
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Default account identifier for single-account and legacy store installations.
const defaultStoreAccountId = 'default';

/// Maximum trimmed length for a human-readable store account label.
const _maxStoreAccountLabelLength = 64;

/// Matches a canonical lowercase store account slug (1 to 32 characters).
final _storeAccountIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$');

/// Maximum number of configured accounts per store.
const maxStoreAccounts = 16;

/// Maximum number of private Steam App IDs stored on a Steam credential.
const maxSteamPrivateAppIds = 100;

/// Matches a positive Steam numeric App ID (up to 10 digits).
final steamAppIdPattern = RegExp(r'^[1-9]\d{0,9}$');

/// Matches a 17-digit SteamID64 identifier.
final steamIdPattern = RegExp(r'^\d{17}$');

/// Matches a Steam Web API key (1 to 128 ASCII alphanumeric characters).
final steamApiKeyPattern = RegExp(r'^[a-zA-Z0-9]{1,128}$');

/// Matches a Steam login username acceptable to DepotDownloader flags.
final steamUsernamePattern = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}$');

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Returns true when [value] is a valid store account identifier.
bool isValidStoreAccountId(String value) =>
    _storeAccountIdPattern.hasMatch(value);

/// Returns true when [value] is a safe display label for a store account.
bool isValidStoreAccountLabel(String value) =>
    value.trim().length <= _maxStoreAccountLabelLength &&
    !_controlChars.hasMatch(value);

/// Derives a unique, valid store account slug from [label].
///
/// Lowercases ASCII alphanumerics separated by single hyphens, trims to 32
/// characters, and avoids `'default'` and any identifier in [existing].
String slugifyStoreAccountLabel(
  String label, {
  Iterable<String> existing = const [],
}) {
  final taken = {defaultStoreAccountId, ...existing};
  final raw = label
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  var base = raw.isEmpty ? 'account' : raw;
  if (base.length > 32) {
    base = base.substring(0, 32).replaceAll(RegExp(r'-+$'), '');
  }
  if (base.isEmpty) base = 'account';
  if (!taken.contains(base)) return base;
  for (var index = 2; ; index++) {
    final suffix = '-$index';
    final prefixMax = 32 - suffix.length;
    var prefix = base.length > prefixMax ? base.substring(0, prefixMax) : base;
    prefix = prefix.replaceAll(RegExp(r'-+$'), '');
    if (prefix.isEmpty) prefix = 'account';
    final candidate = '$prefix$suffix';
    if (!taken.contains(candidate)) return candidate;
  }
}

/// Returns true when [name] is a safe single path segment on Windows, macOS and Linux.
bool isPortableName(String name, {int maxLength = 255}) =>
    name.isNotEmpty &&
    name.length <= maxLength &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !_invalidNameChars.hasMatch(name) &&
    !_reservedWindowsName.hasMatch(name);

/// Returns true when [value] is a non-empty forward-slash relative path whose
/// segments are all valid portable names.
bool isPortablePath(String value) =>
    value.isNotEmpty &&
    value.length <= 2048 &&
    value.split('/').every(isPortableName);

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

/// Validates a secure origin URI.
///
/// Accepts `https` or loopback `http` (`127.0.0.1`, `::1`, and `localhost`
/// when [allowLocalhost] is true), plus `wss` and loopback `ws` when
/// [allowWebSocket] is true. Rejects empty hosts, embedded credentials, `@` in
/// authority, backslashes, invalid ports, query parameters, fragments, and
/// non-root paths when [allowPath] is false.
///
/// [allowPath] defaults to `true` to keep existing callers (such as
/// `parseServerOrigin` and `PartDownloader`) backward compatible.
Uri validateSecureOrigin(
  Uri uri, {
  bool allowPath = true,
  bool allowLocalhost = true,
  bool allowWebSocket = false,
}) {
  final raw = uri.toString();
  final rawLower = raw.toLowerCase();
  final local = allowLocalhost
      ? const {'127.0.0.1', '::1', 'localhost'}
      : const {'127.0.0.1', '::1'};
  final secureScheme = allowWebSocket
      ? (uri.scheme == 'https' || uri.scheme == 'wss')
      : uri.scheme == 'https';
  final localScheme = allowWebSocket
      ? (uri.scheme == 'http' || uri.scheme == 'ws')
      : uri.scheme == 'http';
  final invalidPort = uri.hasPort && (uri.port < 1 || uri.port > 65535);
  final invalidPath = !allowPath && uri.path.isNotEmpty && uri.path != '/';
  if (uri.host.isEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      raw.contains('\\') ||
      rawLower.contains('%5c') ||
      invalidPort ||
      invalidPath ||
      !(secureScheme || (localScheme && local.contains(uri.host)))) {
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
