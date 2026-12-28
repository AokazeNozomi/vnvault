import 'dart:convert';

import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import 'manifest.dart';
import 'types.dart';

bool _validLoginField(String value, int maxLength) =>
    value.isNotEmpty &&
    value.length <= maxLength &&
    !controlCharactersPattern.hasMatch(value);

Map<String, Json> validateStorePurchases(
  List<dynamic> entries, {
  required bool numericIds,
  required bool allowUploadId,
  required Set<String> allowedHosts,
}) {
  final purchases = <String, Json>{};
  for (final row in entries.cast<Json>()) {
    final id = row['id'] as String;
    final title = row['title'] as String;
    if (id.trim().isEmpty ||
        id.length > 256 ||
        (numericIds && !numericIdPattern.hasMatch(id)) ||
        purchases.containsKey(id) ||
        title.trim().isEmpty ||
        title.length > 1024 ||
        row['isAdult'] is! bool ||
        !isSha256Hex(row['sha256'] as String)) {
      throw const FormatException();
    }
    if (row.containsKey('uploadId')) {
      if (!allowUploadId ||
          row.containsKey('url') ||
          !numericIdPattern.hasMatch(row['uploadId'] as String)) {
        throw const FormatException();
      }
    } else {
      validateAllowedHttpsOrigin(
        Uri.parse(row['url'] as String),
        allowedHosts,
      );
    }
    purchases[id] = row;
  }
  return purchases;
}

/// Typed, cookie-free credential stored inside `<id>[.acct-<account>].secret`.
/// An approved purchase export may be the entire catalog or supplement a
/// linked account; in the latter case it does not grant ownership.
sealed class StoreCredential {
  const StoreCredential();

  Map<String, Json> get purchases => const {};
  bool get hasSession => true;
  String get authType;
  String? get accountHint => null;

  String toStorageString();

  List<Json> redactedPurchases({required bool standardOnly}) => [
    for (final row in purchases.values)
      if (!standardOnly || row['isAdult'] == false)
        {
          'id': row['id'],
          'title': row['title'],
          'isAdult': row['isAdult'],
          if (row.containsKey('uploadId')) 'uploadId': row['uploadId'],
        },
  ];

  static StoreCredential parseAccount(
    Json data,
    String rawCredential,
    Set<String> allowedHosts,
  ) {
    try {
      if (utf8.encode(rawCredential).length > 262144) {
        throw const FormatException();
      }
      return StoreCredential.parse(data, rawCredential, allowedHosts);
    } on Object {
      // Do not let parser errors expose the credential or signed URLs.
      throw const FormatException(
        'Invalid store credential or purchase export',
      );
    }
  }

  static StoreCredential parse(
    Json data,
    String credential,
    Set<String> allowedHosts,
  ) {
    final id = data['id'] as String?;
    final linked = data['authHost'] != null;
    final raw = credential.trimLeft();
    if (raw.startsWith('[')) {
      final entries = jsonDecode(raw) as List<dynamic>;
      return PurchaseExportCredential(
        purchases: validateStorePurchases(
          entries,
          numericIds: false,
          allowUploadId: false,
          allowedHosts: allowedHosts,
        ),
      );
    }
    if (linked && raw.startsWith('{')) {
      final map = jsonDecode(raw) as Json;
      if (map.containsKey('cookie')) {
        throw const FormatException();
      }
      final type = map['type'];
      if (type is String) {
        return switch (type) {
          'gog_oauth' when id == 'store-gog' => _parseGogOAuth(
            map,
            allowedHosts,
          ),
          'itch_oauth' when id == 'store-itch' => _parseItchOAuth(
            map,
            allowedHosts,
          ),
          'jast_login' when id == 'store-jast' => _parseJastLogin(map),
          'jast_session' when id == 'store-jast' => _parseJastSession(
            map,
            allowedHosts,
          ),
          'dlsite_login' when id == 'store-dlsite' => _parseDlsiteLogin(map),
          _ => throw const FormatException(),
        };
      }
      if (!map.containsKey('token') || map.containsKey('auth')) {
        throw const FormatException();
      }
      final token = map['token'] as String;
      if (!asciiTokenPattern.hasMatch(token)) {
        throw const FormatException();
      }
      final entries = map['purchases'] as List<dynamic>;
      return ApiTokenCredential(
        token: token,
        purchases: validateStorePurchases(
          entries,
          numericIds: id == 'store-gog' || id == 'store-itch',
          allowUploadId: id == 'store-itch',
          allowedHosts: allowedHosts,
        ),
      );
    }
    if (linked) {
      if (!asciiTokenPattern.hasMatch(credential)) {
        throw const FormatException();
      }
      return ApiTokenCredential(token: credential);
    }
    throw const FormatException();
  }

  static GogOAuthCredential _parseGogOAuth(
    Json map,
    Set<String> allowedHosts,
  ) {
    final refreshToken = map['refreshToken'];
    if (refreshToken is! String || !asciiTokenPattern.hasMatch(refreshToken)) {
      throw const FormatException();
    }
    final entries = map.containsKey('purchases')
        ? map['purchases'] as List<dynamic>
        : const <dynamic>[];
    return GogOAuthCredential(
      refreshToken: refreshToken,
      purchases: validateStorePurchases(
        entries,
        numericIds: true,
        allowUploadId: false,
        allowedHosts: allowedHosts,
      ),
    );
  }

  static ItchOAuthCredential _parseItchOAuth(
    Json map,
    Set<String> allowedHosts,
  ) {
    final accessToken = map['accessToken'];
    final refreshToken = map['refreshToken'];
    if (accessToken is! String ||
        !asciiTokenPattern.hasMatch(accessToken) ||
        (refreshToken != null &&
            (refreshToken is! String ||
                !asciiTokenPattern.hasMatch(refreshToken)))) {
      throw const FormatException();
    }
    final entries = map.containsKey('purchases')
        ? map['purchases'] as List<dynamic>
        : const <dynamic>[];
    return ItchOAuthCredential(
      accessToken: accessToken,
      refreshToken: refreshToken as String?,
      purchases: validateStorePurchases(
        entries,
        numericIds: true,
        allowUploadId: true,
        allowedHosts: allowedHosts,
      ),
    );
  }

  static JastLoginCredential _parseJastLogin(Json map) {
    final email = map['email'];
    final password = map['password'];
    if (email is! String ||
        password is! String ||
        !_validLoginField(email.trim(), 254) ||
        !_validLoginField(password, 512)) {
      throw const FormatException();
    }
    return JastLoginCredential(email: email.trim(), password: password);
  }

  static JastSessionCredential _parseJastSession(
    Json map,
    Set<String> allowedHosts,
  ) {
    final refreshToken = map['refreshToken'];
    final email = map['email'];
    if (refreshToken is! String ||
        !asciiTokenPattern.hasMatch(refreshToken) ||
        (email != null &&
            (email is! String || !_validLoginField(email.trim(), 254)))) {
      throw const FormatException();
    }
    final entries = map.containsKey('purchases')
        ? map['purchases'] as List<dynamic>
        : const <dynamic>[];
    return JastSessionCredential(
      refreshToken: refreshToken,
      email: (email as String?)?.trim(),
      purchases: validateStorePurchases(
        entries,
        numericIds: false,
        allowUploadId: false,
        allowedHosts: allowedHosts,
      ),
    );
  }

  static DlsiteLoginCredential _parseDlsiteLogin(Json map) {
    final loginId = map['loginId'];
    final password = map['password'];
    if (loginId is! String ||
        password is! String ||
        !_validLoginField(loginId.trim(), 254) ||
        !_validLoginField(password, 512)) {
      throw const FormatException();
    }
    return DlsiteLoginCredential(loginId: loginId.trim(), password: password);
  }
}

final class PurchaseExportCredential extends StoreCredential {
  const PurchaseExportCredential({required this.purchases});

  @override
  final Map<String, Json> purchases;

  @override
  bool get hasSession => false;

  @override
  String get authType => 'purchase_export';

  @override
  String toStorageString() => jsonEncode(purchases.values.toList());
}

final class ApiTokenCredential extends StoreCredential {
  const ApiTokenCredential({required this.token, this.purchases = const {}});

  final String token;

  @override
  final Map<String, Json> purchases;

  @override
  String get authType => 'api_key';

  @override
  String toStorageString() => purchases.isEmpty
      ? token
      : jsonEncode({'token': token, 'purchases': purchases.values.toList()});
}

final class GogOAuthCredential extends StoreCredential {
  const GogOAuthCredential({
    required this.refreshToken,
    this.purchases = const {},
  });

  final String refreshToken;

  @override
  final Map<String, Json> purchases;

  @override
  String get authType => 'oauth';

  @override
  String toStorageString() => jsonEncode({
    'type': 'gog_oauth',
    'refreshToken': refreshToken,
    if (purchases.isNotEmpty) 'purchases': purchases.values.toList(),
  });
}

final class ItchOAuthCredential extends StoreCredential {
  const ItchOAuthCredential({
    required this.accessToken,
    this.refreshToken,
    this.purchases = const {},
  });

  final String accessToken;
  final String? refreshToken;

  @override
  final Map<String, Json> purchases;

  @override
  String get authType => 'oauth';

  @override
  String toStorageString() => jsonEncode({
    'type': 'itch_oauth',
    'accessToken': accessToken,
    'refreshToken': ?refreshToken,
    if (purchases.isNotEmpty) 'purchases': purchases.values.toList(),
  });
}

final class JastLoginCredential extends StoreCredential {
  const JastLoginCredential({required this.email, required this.password});

  final String email;
  final String password;

  @override
  String get authType => 'login';

  @override
  String? get accountHint => email;

  @override
  String toStorageString() => jsonEncode({
    'type': 'jast_login',
    'email': email,
    'password': password,
  });
}

final class JastSessionCredential extends StoreCredential {
  const JastSessionCredential({
    required this.refreshToken,
    this.email,
    this.purchases = const {},
  });

  final String refreshToken;
  final String? email;

  @override
  final Map<String, Json> purchases;

  @override
  String get authType => 'oauth';

  @override
  String? get accountHint => email;

  @override
  String toStorageString() => jsonEncode({
    'type': 'jast_session',
    'refreshToken': refreshToken,
    'email': ?email,
    if (purchases.isNotEmpty) 'purchases': purchases.values.toList(),
  });
}

final class DlsiteLoginCredential extends StoreCredential {
  const DlsiteLoginCredential({required this.loginId, required this.password});

  final String loginId;
  final String password;

  @override
  String get authType => 'login';

  @override
  String? get accountHint => loginId;

  @override
  String toStorageString() => jsonEncode({
    'type': 'dlsite_login',
    'loginId': loginId,
    'password': password,
  });
}

/// Incoming one-shot credential exchange payloads accepted by
/// `Extensions.setCredential` and never persisted verbatim.
sealed class StoreCredentialExchange {
  const StoreCredentialExchange();
}

final class GogOAuthCodeExchange extends StoreCredentialExchange {
  const GogOAuthCodeExchange(this.codeOrUrl);
  final String codeOrUrl;
}

final class ItchOAuthCodeExchange extends StoreCredentialExchange {
  const ItchOAuthCodeExchange({required this.code, required this.state});
  final String code;
  final String state;
}

final class JastLoginExchange extends StoreCredentialExchange {
  const JastLoginExchange({required this.email, required this.password});
  final String email;
  final String password;
}

final class JastTwoFactorExchange extends StoreCredentialExchange {
  const JastTwoFactorExchange({required this.state, required this.code});
  final String state;
  final String code;
}

final class JastMagicLinkStartExchange extends StoreCredentialExchange {
  const JastMagicLinkStartExchange({required this.email});
  final String email;
}

final class JastMagicLinkPollExchange extends StoreCredentialExchange {
  const JastMagicLinkPollExchange({required this.state});
  final String state;
}

final class DlsiteLoginExchange extends StoreCredentialExchange {
  const DlsiteLoginExchange({required this.loginId, required this.password});
  final String loginId;
  final String password;
}

StoreCredentialExchange? tryParseStoreCredentialExchange(
  Json data,
  String raw,
) {
  if (data['repository'] != 'bundled' || data['kind'] != 'store') return null;
  final trimmed = raw.trimLeft();
  if (!trimmed.startsWith('{')) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    return null;
  }
  if (decoded is! Json || !decoded.containsKey('auth')) return null;
  if (decoded.containsKey('cookie')) {
    throw const FormatException('Invalid store credential');
  }
  final id = data['id'] as String?;
  final auth = decoded['auth'];
  try {
    return switch ((id, auth)) {
      ('store-gog', 'gog_oauth_code') => _parseGogExchange(decoded),
      ('store-itch', 'itch_oauth_code') => _parseItchExchange(decoded),
      ('store-jast', 'jast_login') => _parseJastExchange(decoded),
      ('store-jast', 'jast_two_factor') => _parseJastTwoFactorExchange(
        decoded,
      ),
      ('store-jast', 'jast_magic_link_start') =>
        _parseJastMagicLinkStartExchange(decoded),
      ('store-jast', 'jast_magic_link_poll') =>
        _parseJastMagicLinkPollExchange(decoded),
      ('store-dlsite', 'dlsite_login') => _parseDlsiteExchange(decoded),
      _ => throw const FormatException('Invalid store credential'),
    };
  } on Object {
    throw const FormatException('Invalid store credential');
  }
}

GogOAuthCodeExchange _parseGogExchange(Json map) {
  final code = map['code'];
  if (code is! String ||
      code.trim().isEmpty ||
      code.trim().length > 4096 ||
      controlCharactersPattern.hasMatch(code.trim())) {
    throw const FormatException();
  }
  return GogOAuthCodeExchange(code.trim());
}

ItchOAuthCodeExchange _parseItchExchange(Json map) {
  final code = map['code'];
  final state = map['state'];
  if (code is! String ||
      state is! String ||
      code.trim().isEmpty ||
      state.trim().isEmpty ||
      code.trim().length > 2048 ||
      state.trim().length > 256 ||
      controlCharactersPattern.hasMatch(code.trim()) ||
      controlCharactersPattern.hasMatch(state.trim())) {
    throw const FormatException();
  }
  return ItchOAuthCodeExchange(code: code.trim(), state: state.trim());
}

JastLoginExchange _parseJastExchange(Json map) {
  final email = map['email'];
  final password = map['password'];
  if (email is! String ||
      password is! String ||
      !_validLoginField(email.trim(), 254) ||
      !_validLoginField(password, 512)) {
    throw const FormatException();
  }
  return JastLoginExchange(email: email.trim(), password: password);
}

JastTwoFactorExchange _parseJastTwoFactorExchange(Json map) {
  final state = map['state'];
  final code = map['code'];
  if (state is! String ||
      code is! String ||
      controlCharactersPattern.hasMatch(state) ||
      controlCharactersPattern.hasMatch(code) ||
      !_validLoginField(state.trim(), 256) ||
      !_validLoginField(code.trim(), 64)) {
    throw const FormatException();
  }
  return JastTwoFactorExchange(state: state.trim(), code: code.trim());
}

JastMagicLinkStartExchange _parseJastMagicLinkStartExchange(Json map) {
  final email = map['email'];
  if (email is! String ||
      controlCharactersPattern.hasMatch(email) ||
      !_validLoginField(email.trim(), 254) ||
      !email.trim().contains('@')) {
    throw const FormatException();
  }
  return JastMagicLinkStartExchange(email: email.trim());
}

JastMagicLinkPollExchange _parseJastMagicLinkPollExchange(Json map) {
  final state = map['state'];
  if (state is! String ||
      controlCharactersPattern.hasMatch(state) ||
      !_validLoginField(state.trim(), 256)) {
    throw const FormatException();
  }
  return JastMagicLinkPollExchange(state: state.trim());
}

DlsiteLoginExchange _parseDlsiteExchange(Json map) {
  final loginId = map['loginId'];
  final password = map['password'];
  if (loginId is! String ||
      password is! String ||
      !_validLoginField(loginId.trim(), 254) ||
      !_validLoginField(password, 512)) {
    throw const FormatException();
  }
  return DlsiteLoginExchange(loginId: loginId.trim(), password: password);
}
