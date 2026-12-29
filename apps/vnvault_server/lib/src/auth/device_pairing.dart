import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;

import '../filesystem/random_token.dart';
import 'http_auth.dart';

const devicePairingAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const devicePairingCodeTtlSeconds = 300;
const devicePairingHandoffTtlSeconds = 60;
const devicePairingPollIntervalSeconds = 2;
const devicePairingMaxPending = 1000;

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
final _codeChallengePattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
final _codeVerifierPattern = RegExp(r'^[A-Za-z0-9._~-]{43,128}$');
final _rng = Random.secure();

String validateDeviceName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.length > 80 ||
      _controlChars.hasMatch(trimmed)) {
    throw const AuthReject(400);
  }
  return trimmed;
}

String validateCodeChallenge(String raw) {
  if (!_codeChallengePattern.hasMatch(raw)) {
    throw const AuthReject(400);
  }
  return raw;
}

String validateCodeVerifier(String raw) {
  if (!_codeVerifierPattern.hasMatch(raw)) {
    throw const AuthReject(400);
  }
  return raw;
}

bool verifyPkce(String verifier, String challenge) {
  if (!_codeVerifierPattern.hasMatch(verifier) ||
      !_codeChallengePattern.hasMatch(challenge)) {
    return false;
  }
  final computed = base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');
  return authMatches(computed, challenge);
}

String generateUserCode() {
  final buffer = StringBuffer();
  for (var i = 0; i < 8; i++) {
    if (i == 4) buffer.write('-');
    buffer.write(
      devicePairingAlphabet[_rng.nextInt(devicePairingAlphabet.length)],
    );
  }
  return buffer.toString();
}

String normalizeUserCode(String raw) {
  final compact = raw
      .trim()
      .toUpperCase()
      .replaceAll('-', '')
      .replaceAll(' ', '');
  if (compact.length != 8) {
    throw const AuthReject(400);
  }
  for (var i = 0; i < compact.length; i++) {
    if (!devicePairingAlphabet.contains(compact[i])) {
      throw const AuthReject(400);
    }
  }
  return '${compact.substring(0, 4)}-${compact.substring(4, 8)}';
}

/// Minimal storage contract so [DevicePairingService] can be unit tested
/// without a live PostgreSQL instance while keeping all SQL in [AuthStore].
abstract interface class DevicePairingStore {
  Future<bool> insertPairing({
    required String deviceCodeHash,
    required String userCode,
    required String codeChallenge,
    required String deviceName,
    required bool handoff,
    required String status,
    required int ttlSeconds,
    String? approvedOwner,
    String? approvedDisplayName,
    Set<String>? approvedScopes,
    String? approvedMode,
    String? approvedSessionId,
  });

  Future<bool> decidePairing({
    required String userCode,
    required bool approve,
    required String owner,
    String? displayName,
    required Set<String> scopes,
    required String mode,
    String? sessionId,
  });

  Future<Map<String, Object?>> pollPairing({
    String? deviceCodeHash,
    String? pairingCode,
    required String codeVerifier,
    required String currentMode,
    required bool allowLocalFallback,
  });
}

class DevicePairingService {
  DevicePairingService(this.store);
  final DevicePairingStore store;

  Future<String> _insertWithUniqueCode({
    required String deviceCodeHash,
    required String codeChallenge,
    required String deviceName,
    required bool handoff,
    required String status,
    required int ttlSeconds,
    String? approvedOwner,
    String? approvedDisplayName,
    Set<String>? approvedScopes,
    String? approvedMode,
    String? approvedSessionId,
  }) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final userCode = generateUserCode();
      final inserted = await store.insertPairing(
        deviceCodeHash: deviceCodeHash,
        userCode: userCode,
        codeChallenge: codeChallenge,
        deviceName: deviceName,
        handoff: handoff,
        status: status,
        ttlSeconds: ttlSeconds,
        approvedOwner: approvedOwner,
        approvedDisplayName: approvedDisplayName,
        approvedScopes: approvedScopes,
        approvedMode: approvedMode,
        approvedSessionId: approvedSessionId,
      );
      if (inserted) return userCode;
    }
    throw const AuthReject(503);
  }

  Future<Map<String, Object?>> start({
    required String deviceName,
    required String codeChallenge,
    required Uri origin,
  }) async {
    final validName = validateDeviceName(deviceName);
    final validChallenge = validateCodeChallenge(codeChallenge);
    final deviceCode = randomBase64UrlToken();
    final userCode = await _insertWithUniqueCode(
      deviceCodeHash: authDigest(deviceCode).toString(),
      codeChallenge: validChallenge,
      deviceName: validName,
      handoff: false,
      status: 'pending',
      ttlSeconds: devicePairingCodeTtlSeconds,
    );
    return {
      'deviceCode': deviceCode,
      'userCode': userCode,
      'verificationUri': origin.resolve('/?pair=1').toString(),
      'expiresIn': devicePairingCodeTtlSeconds,
      'interval': devicePairingPollIntervalSeconds,
    };
  }

  Future<Map<String, Object?>> authorize({
    required String userCode,
    required bool approve,
    required String owner,
    String? displayName,
    required Set<String> scopes,
    required String mode,
    String? sessionId,
  }) async {
    final normalized = normalizeUserCode(userCode);
    final updated = await store.decidePairing(
      userCode: normalized,
      approve: approve,
      owner: owner,
      displayName: displayName,
      scopes: scopes,
      mode: mode,
      sessionId: sessionId,
    );
    if (!updated) throw const AuthReject(404);
    return {'ok': true, 'status': approve ? 'approved' : 'denied'};
  }

  Future<Map<String, Object?>> createHandoff({
    required String deviceName,
    required String codeChallenge,
    required String owner,
    String? displayName,
    required Set<String> scopes,
    required String mode,
    String? sessionId,
  }) async {
    final validName = validateDeviceName(deviceName);
    final validChallenge = validateCodeChallenge(codeChallenge);
    final pairingCode = await _insertWithUniqueCode(
      deviceCodeHash: authDigest(randomBase64UrlToken()).toString(),
      codeChallenge: validChallenge,
      deviceName: validName,
      handoff: true,
      status: 'approved',
      ttlSeconds: devicePairingHandoffTtlSeconds,
      approvedOwner: owner,
      approvedDisplayName: displayName,
      approvedScopes: scopes,
      approvedMode: mode,
      approvedSessionId: sessionId,
    );
    return {
      'pairingCode': pairingCode,
      'expiresIn': devicePairingHandoffTtlSeconds,
    };
  }

  Future<Map<String, Object?>> poll({
    String? deviceCode,
    String? pairingCode,
    required String codeVerifier,
    required String currentMode,
    required bool allowLocalFallback,
  }) async {
    if ((deviceCode == null) == (pairingCode == null)) {
      throw const AuthReject(400);
    }
    final validVerifier = validateCodeVerifier(codeVerifier);
    String? deviceCodeHash;
    String? normalizedPairingCode;
    if (deviceCode != null) {
      if (deviceCode.isEmpty || deviceCode.length > 128) {
        throw const AuthReject(400);
      }
      deviceCodeHash = authDigest(deviceCode).toString();
    } else {
      normalizedPairingCode = normalizeUserCode(pairingCode!);
    }
    return store.pollPairing(
      deviceCodeHash: deviceCodeHash,
      pairingCode: normalizedPairingCode,
      codeVerifier: validVerifier,
      currentMode: currentMode,
      allowLocalFallback: allowLocalFallback,
    );
  }
}
