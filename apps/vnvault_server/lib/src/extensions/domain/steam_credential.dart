import 'dart:convert';

import 'package:vnvault_client/validation.dart' as validation;

/// Parsed Steam Web API and optional DepotDownloader credential.
///
/// Accepts either the legacy catalog-only `<SteamID64>:<WebApiKey>` format or
/// a JSON object with `steamId`, `apiKey`, optional `username`, optional `os`,
/// and optional `privateAppIds`. Raw Steam passwords and arbitrary keys are
/// rejected.
final class SteamCredential {
  SteamCredential({
    required this.steamId,
    required this.apiKey,
    this.username,
    this.operatingSystem = 'windows',
    List<String> privateAppIds = const [],
  }) : privateAppIds = List.unmodifiable(privateAppIds);

  static const maxPrivateAppIds = validation.maxSteamPrivateAppIds;
  static final appIdPattern = validation.steamAppIdPattern;
  static final steamIdPattern = validation.steamIdPattern;
  static final apiKeyPattern = validation.steamApiKeyPattern;
  static final usernamePattern = validation.steamUsernamePattern;
  static const allowedOperatingSystems = {'windows', 'linux', 'macos'};
  static const _allowedJsonKeys = {
    'steamId',
    'apiKey',
    'username',
    'os',
    'privateAppIds',
  };
  static const _allowedUpdateKeys = {'keepCredentials', ..._allowedJsonKeys};
  static final _legacyPattern = RegExp(r'^(\d{17}):([a-zA-Z0-9]{1,128})$');

  final String steamId;
  final String apiKey;
  final String? username;
  final String operatingSystem;
  final List<String> privateAppIds;

  bool get canDownloadDepot => username != null;

  static List<String> _parsePrivateAppIds(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List<dynamic> || raw.length > maxPrivateAppIds) {
      throw const FormatException();
    }
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      if (item is! String || !appIdPattern.hasMatch(item) || !seen.add(item)) {
        throw const FormatException();
      }
      result.add(item);
    }
    return result;
  }

  static String? _parseUsername(Object? raw) {
    if (raw == null) return null;
    if (raw is! String || !usernamePattern.hasMatch(raw)) {
      throw const FormatException();
    }
    return raw;
  }

  static String _parseOs(Object? raw) {
    if (raw == null) return 'windows';
    if (raw is! String || !allowedOperatingSystems.contains(raw)) {
      throw const FormatException();
    }
    return raw;
  }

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
        return SteamCredential(
          steamId: steamId,
          apiKey: apiKey,
          username: _parseUsername(decoded['username']),
          operatingSystem: _parseOs(decoded['os']),
          privateAppIds: _parsePrivateAppIds(decoded['privateAppIds']),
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

  /// Parses a credential update that may set `keepCredentials: true` to retain
  /// the existing account's saved `steamId` and `apiKey` while editing options.
  factory SteamCredential.parseForUpdate(
    String raw, {
    SteamCredential? existing,
  }) {
    if (raw.trimLeft().startsWith('{')) {
      try {
        if (utf8.encode(raw).length > 4096) {
          throw const FormatException();
        }
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> &&
            decoded['keepCredentials'] == true) {
          if (existing == null ||
              !_allowedUpdateKeys.containsAll(decoded.keys)) {
            throw const FormatException();
          }
          final steamId = decoded.containsKey('steamId')
              ? decoded['steamId']
              : existing.steamId;
          final apiKey = decoded.containsKey('apiKey')
              ? decoded['apiKey']
              : existing.apiKey;
          if (steamId is! String ||
              !steamIdPattern.hasMatch(steamId) ||
              apiKey is! String ||
              !apiKeyPattern.hasMatch(apiKey)) {
            throw const FormatException();
          }
          final username = decoded.containsKey('username')
              ? (decoded['username'] == ''
                    ? null
                    : _parseUsername(decoded['username']))
              : existing.username;
          final operatingSystem = decoded.containsKey('os')
              ? _parseOs(decoded['os'])
              : existing.operatingSystem;
          final privateAppIds = decoded.containsKey('privateAppIds')
              ? _parsePrivateAppIds(decoded['privateAppIds'])
              : existing.privateAppIds;
          return SteamCredential(
            steamId: steamId,
            apiKey: apiKey,
            username: username,
            operatingSystem: operatingSystem,
            privateAppIds: privateAppIds,
          );
        }
      } on Object {
        throw const FormatException('Invalid Steam credential');
      }
    }
    return SteamCredential.parse(raw);
  }

  String toStorageString() {
    if (username == null &&
        operatingSystem == 'windows' &&
        privateAppIds.isEmpty) {
      return '$steamId:$apiKey';
    }
    return jsonEncode({
      'steamId': steamId,
      'apiKey': apiKey,
      if (username != null) 'username': username,
      'os': operatingSystem,
      if (privateAppIds.isNotEmpty) 'privateAppIds': privateAppIds,
    });
  }

  static String? tryParseApiKey(String raw) {
    try {
      return SteamCredential.parse(raw).apiKey;
    } on FormatException {
      return null;
    }
  }
}
