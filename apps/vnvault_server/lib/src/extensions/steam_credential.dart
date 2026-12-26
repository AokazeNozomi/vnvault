import 'dart:convert';

/// Parsed Steam Web API and optional DepotDownloader credential.
///
/// Accepts either the legacy catalog-only `<SteamID64>:<WebApiKey>` format or
/// a JSON object with `steamId`, `apiKey`, optional `username`, and optional
/// `os`. Raw Steam passwords and arbitrary keys are rejected.
final class SteamCredential {
  const SteamCredential({
    required this.steamId,
    required this.apiKey,
    this.username,
    this.operatingSystem = 'windows',
  });

  static final steamIdPattern = RegExp(r'^\d{17}$');
  static final apiKeyPattern = RegExp(r'^[a-zA-Z0-9]{1,128}$');
  static final usernamePattern = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}$');
  static const allowedOperatingSystems = {'windows', 'linux', 'macos'};
  static const _allowedJsonKeys = {'steamId', 'apiKey', 'username', 'os'};
  static final _legacyPattern = RegExp(r'^(\d{17}):([a-zA-Z0-9]{1,128})$');

  final String steamId;
  final String apiKey;
  final String? username;
  final String operatingSystem;

  bool get canDownloadDepot => username != null;

  factory SteamCredential.parse(String raw) {
    try {
      if (utf8.encode(raw).length > 4096) {
        throw const FormatException();
      }
      if (raw.trimLeft().startsWith('{')) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic> ||
            !_allowedJsonKeys.containsAll(decoded.keys)) {
          throw const FormatException();
        }
        final steamId = decoded['steamId'];
        final apiKey = decoded['apiKey'];
        if (steamId is! String ||
            !steamIdPattern.hasMatch(steamId) ||
            apiKey is! String ||
            !apiKeyPattern.hasMatch(apiKey)) {
          throw const FormatException();
        }
        final rawUsername = decoded['username'];
        String? username;
        if (rawUsername != null) {
          if (rawUsername is! String ||
              !usernamePattern.hasMatch(rawUsername)) {
            throw const FormatException();
          }
          username = rawUsername;
        }
        final rawOs = decoded['os'];
        var operatingSystem = 'windows';
        if (rawOs != null) {
          if (rawOs is! String || !allowedOperatingSystems.contains(rawOs)) {
            throw const FormatException();
          }
          operatingSystem = rawOs;
        }
        return SteamCredential(
          steamId: steamId,
          apiKey: apiKey,
          username: username,
          operatingSystem: operatingSystem,
        );
      }
      final match = _legacyPattern.firstMatch(raw);
      if (match == null) {
        throw const FormatException();
      }
      return SteamCredential(steamId: match[1]!, apiKey: match[2]!);
    } on Object {
      // Never include the raw credential value in parse errors.
      throw const FormatException('Invalid Steam credential');
    }
  }

  static String? tryParseApiKey(String raw) {
    try {
      return SteamCredential.parse(raw).apiKey;
    } on FormatException {
      return null;
    }
  }
}
