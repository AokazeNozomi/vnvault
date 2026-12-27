import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

final class AuthReject implements Exception {
  const AuthReject(this.status);
  final int status;
}

Set<String> authCsv(String? value) =>
    value?.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet() ??
    {};

Digest authDigest(String text) => sha256.convert(utf8.encode(text));
bool authMatches(String a, String b) => authDigest(a) == authDigest(b);

/// Validates and canonicalizes an HTTP(S) public origin or issuer URL.
///
/// Checks the raw string for backslashes before `Uri.tryParse` (because Dart
/// rewrites `\` to `/`) and delegates scheme/host/port/path checks to the
/// shared [validateSecureOrigin] helper with `allowPath` forwarded explicitly.
Uri canonicalOrigin(String value, {bool allowPath = false}) {
  if (value.contains('\\')) {
    throw StateError('Invalid public origin or issuer');
  }
  final uri = Uri.tryParse(value);
  if (uri == null) {
    throw StateError('Invalid public origin or issuer');
  }
  try {
    validateSecureOrigin(
      uri,
      allowPath: allowPath,
      allowLocalhost: true,
      allowWebSocket: false,
    );
  } on FormatException {
    throw StateError('Invalid public origin or issuer');
  }
  return allowPath ? uri : Uri.parse(uri.origin);
}
