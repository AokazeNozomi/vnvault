import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'session_token_store_io.dart'
    if (dart.library.js_interop) 'session_token_store_web.dart'
    as platform;

/// Computes a deterministic SHA-256 key for a normalized server origin.
String normalizeOriginKey(Uri origin) {
  final scheme = origin.scheme.toLowerCase();
  final host = origin.host.toLowerCase();
  final isDefaultPort =
      !origin.hasPort ||
      (scheme == 'https' && origin.port == 443) ||
      (scheme == 'http' && origin.port == 80);
  final normalized = Uri(
    scheme: scheme,
    host: host,
    port: isDefaultPort ? null : origin.port,
  ).toString();
  return sha256.convert(utf8.encode(normalized)).toString();
}

/// Persists non-vault standard server session tokens keyed by normalized origin.
/// Never stores Private Vault tokens or passphrases.
abstract interface class SessionTokenStore {
  Future<String?> read(Uri origin);
  Future<void> write(Uri origin, String token);
  Future<void> delete(Uri origin);
  Future<Uri?> readLastOrigin();
  Future<void> writeLastOrigin(Uri origin);
  Future<void> clearLastOrigin();
}

SessionTokenStore createSessionTokenStore(String? supportPath) =>
    platform.createPlatformSessionTokenStore(supportPath);
