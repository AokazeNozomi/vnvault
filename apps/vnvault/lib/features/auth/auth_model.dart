import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Formats a human-readable user label while ensuring raw `oidc:<hash>` IDs
/// are never shown directly in the UI.
String? formatUserDisplayLabel({
  String? displayName,
  String? user,
  String? providerName,
}) {
  final trimmedName = displayName?.trim();
  if (trimmedName != null && trimmedName.isNotEmpty) return trimmedName;
  final raw = user?.trim();
  if (raw == null || raw.isEmpty) return null;
  if (raw.startsWith('local:')) {
    final name = raw.substring(6).trim();
    return name.isNotEmpty ? name : null;
  }
  if (raw.startsWith('external:')) {
    final name = raw.substring(9).trim();
    return name.isNotEmpty ? name : null;
  }
  if (raw.startsWith('oidc:')) {
    final provider = providerName?.trim();
    return provider != null && provider.isNotEmpty ? provider : 'SSO';
  }
  return raw;
}

/// Server authentication status and caller capabilities.
class AuthStatus {
  const AuthStatus({
    required this.mode,
    this.providerName,
    this.allowLocalFallback = false,
    this.hasLocalAccount = false,
    this.setupRequired = false,
    this.authenticated = false,
    this.admin = false,
    this.user,
    this.displayName,
    this.scopes = const [],
    this.autoLogin = false,
    this.standardOnly = false,
  });

  factory AuthStatus.fromJson(
    Map<String, dynamic> json, {
    bool defaultAuthenticated = false,
  }) => AuthStatus(
    mode: json['mode'] is String ? json['mode'] as String : 'local',
    providerName: json['providerName'] is String
        ? json['providerName'] as String
        : null,
    allowLocalFallback: json['allowLocalFallback'] == true,
    hasLocalAccount: json['hasLocalAccount'] == true,
    setupRequired: json['setupRequired'] == true,
    authenticated: json['authenticated'] is bool
        ? json['authenticated'] as bool
        : defaultAuthenticated,
    admin: json['admin'] == true,
    user: json['user'] is String ? json['user'] as String : null,
    displayName: json['displayName'] is String
        ? json['displayName'] as String
        : null,
    scopes: json['scopes'] is List
        ? (json['scopes'] as List).whereType<String>().toList()
        : const [],
    autoLogin: json['autoLogin'] == true,
    standardOnly: json['standardOnly'] == true,
  );

  final String mode;
  final String? providerName;
  final bool allowLocalFallback;
  final bool hasLocalAccount;
  final bool setupRequired;
  final bool authenticated;
  final bool admin;
  final String? user;
  final String? displayName;
  final List<String> scopes;
  final bool autoLogin;
  final bool standardOnly;

  String? get userDisplayLabel => formatUserDisplayLabel(
    displayName: displayName,
    user: user,
    providerName: providerName,
  );
}

/// Active native device-pairing or forward-auth handoff attempt.
class DevicePairingSession {
  const DevicePairingSession({
    required this.origin,
    required this.deviceName,
    required this.codeVerifier,
    required this.codeChallenge,
    this.deviceCode,
    this.userCode,
    this.verificationUri,
    this.handoffUri,
    required this.expiresAt,
    required this.interval,
    required this.handoff,
  });

  final Uri origin;
  final String deviceName;
  final String codeVerifier;
  final String codeChallenge;
  final String? deviceCode;
  final String? userCode;
  final Uri? verificationUri;
  final Uri? handoffUri;
  final DateTime expiresAt;
  final Duration interval;
  final bool handoff;

  bool isExpired(DateTime now) => now.isAfter(expiresAt);
}

/// Named API key entry returned by `GET /auth/api-keys`.
class AuthApiKey {
  const AuthApiKey({
    required this.id,
    required this.name,
    this.owner,
    this.displayName,
    required this.scopes,
    required this.activePolicy,
    this.createdAt,
  });

  factory AuthApiKey.fromJson(Map<String, dynamic> json) => AuthApiKey(
    id: json['id'] is String ? json['id'] as String : '',
    name: json['name'] is String ? json['name'] as String : '',
    owner: json['owner'] is String ? json['owner'] as String : null,
    displayName: json['displayName'] is String
        ? json['displayName'] as String
        : null,
    scopes: json['scopes'] is List
        ? (json['scopes'] as List).whereType<String>().toList()
        : const [],
    activePolicy: json['activePolicy'] != false,
    createdAt: json['createdAt'] is String
        ? DateTime.tryParse(json['createdAt'] as String)
        : null,
  );

  final String id;
  final String name;
  final String? owner;
  final String? displayName;
  final List<String> scopes;
  final bool activePolicy;
  final DateTime? createdAt;

  String? get ownerDisplayLabel =>
      formatUserDisplayLabel(displayName: displayName, user: owner);
}

/// Generates a 43-character unpadded base64url PKCE code verifier.
String generateCodeVerifier({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Computes the unpadded base64url SHA-256 challenge for [verifier].
String computeS256Challenge(String verifier) {
  final digest = sha256.convert(ascii.encode(verifier)).bytes;
  return base64Url.encode(digest).replaceAll('=', '');
}

/// Generates a fresh PKCE S256 verifier/challenge pair.
({String verifier, String challenge}) generatePkcePair({Random? random}) {
  final verifier = generateCodeVerifier(random: random);
  return (verifier: verifier, challenge: computeS256Challenge(verifier));
}

/// Immutable authentication state exposed by `AuthController`.
class AuthState {
  const AuthState({
    this.isConnected = false,
    this.isAdmin = false,
    this.origin,
    this.capabilities,
    this.pairing,
    this.error,
    this.busy = false,
    this.token,
    this.autoLoginSuppressed = false,
  });

  final bool isConnected;
  final bool isAdmin;
  final Uri? origin;
  final AuthStatus? capabilities;
  final DevicePairingSession? pairing;
  final String? error;
  final bool busy;

  /// Held strictly in memory on native platforms; always `null` on Web.
  final String? token;

  /// True when the Web URL contains `?error=...` so auto-login cannot loop.
  final bool autoLoginSuppressed;

  AuthState copyWith({
    bool? isConnected,
    bool? isAdmin,
    Uri? origin,
    bool clearOrigin = false,
    AuthStatus? capabilities,
    bool clearCapabilities = false,
    DevicePairingSession? pairing,
    bool clearPairing = false,
    String? error,
    bool clearError = false,
    bool? busy,
    String? token,
    bool clearToken = false,
    bool? autoLoginSuppressed,
  }) => AuthState(
    isConnected: isConnected ?? this.isConnected,
    isAdmin: isAdmin ?? this.isAdmin,
    origin: clearOrigin ? null : (origin ?? this.origin),
    capabilities: clearCapabilities
        ? null
        : (capabilities ?? this.capabilities),
    pairing: clearPairing ? null : (pairing ?? this.pairing),
    error: clearError ? null : (error ?? this.error),
    busy: busy ?? this.busy,
    token: clearToken ? null : (token ?? this.token),
    autoLoginSuppressed: autoLoginSuppressed ?? this.autoLoginSuppressed,
  );
}
