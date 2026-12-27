import 'dart:convert';
import 'dart:math';

final _rng = Random.secure();

/// Returns a cryptographically random base64url token from [byteLength] bytes.
String randomBase64UrlToken([int byteLength = 32, bool stripPadding = true]) {
  final encoded = base64Url.encode(
    List<int>.generate(byteLength, (_) => _rng.nextInt(256)),
  );
  return stripPadding ? encoded.replaceAll('=', '') : encoded;
}

/// Returns a cryptographically random lowercase hex token from [byteLength] bytes.
String randomHexToken([int byteLength = 16]) => List<String>.generate(
  byteLength,
  (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
