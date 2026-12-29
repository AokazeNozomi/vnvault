import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/auth/device_pairing.dart';
import 'package:vnvault_server/src/auth/http_auth.dart';

String _challenge(String verifier) =>
    base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll(
      '=',
      '',
    );

class _FakePairingRow {
  _FakePairingRow({
    required this.deviceCodeHash,
    required this.userCode,
    required this.codeChallenge,
    required this.deviceName,
    required this.handoff,
    required this.status,
    required this.policyId,
    required this.expires,
    this.approvedOwner,
    this.approvedDisplayName,
    this.approvedScopes,
    this.approvedMode,
    this.approvedSessionId,
  });

  final String deviceCodeHash;
  final String userCode;
  final String codeChallenge;
  final String deviceName;
  final bool handoff;
  final String policyId;
  String status;
  DateTime expires;
  String? approvedOwner;
  String? approvedDisplayName;
  Set<String>? approvedScopes;
  String? approvedMode;
  String? approvedSessionId;
}

class _InMemoryPairingStore implements DevicePairingStore {
  _InMemoryPairingStore({this.policyId = 'policy-a'});

  String policyId;
  final rows = <String, _FakePairingRow>{};
  final forcedCollisions = <String>{};
  int insertAttempts = 0;
  DateTime now = DateTime.utc(2026, 1, 1);

  @override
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
  }) async {
    insertAttempts++;
    rows.removeWhere((_, row) => !row.expires.isAfter(now));
    if (rows.length >= devicePairingMaxPending) {
      throw const AuthReject(429);
    }
    if (forcedCollisions.remove(userCode) ||
        rows.values.any((r) => r.userCode == userCode)) {
      return false;
    }
    rows[deviceCodeHash] = _FakePairingRow(
      deviceCodeHash: deviceCodeHash,
      userCode: userCode,
      codeChallenge: codeChallenge,
      deviceName: deviceName,
      handoff: handoff,
      status: status,
      policyId: policyId,
      expires: now.add(Duration(seconds: ttlSeconds)),
      approvedOwner: approvedOwner,
      approvedDisplayName: approvedDisplayName,
      approvedScopes: approvedScopes,
      approvedMode: approvedMode,
      approvedSessionId: approvedSessionId,
    );
    return true;
  }

  @override
  Future<bool> decidePairing({
    required String userCode,
    required bool approve,
    required String owner,
    String? displayName,
    required Set<String> scopes,
    required String mode,
    String? sessionId,
  }) async {
    for (final row in rows.values) {
      if (row.userCode == userCode &&
          row.policyId == policyId &&
          row.status == 'pending' &&
          !row.handoff &&
          row.expires.isAfter(now)) {
        row.status = approve ? 'approved' : 'denied';
        row.approvedOwner = approve ? owner : null;
        row.approvedDisplayName = approve ? displayName : null;
        row.approvedScopes = approve ? scopes : null;
        row.approvedMode = approve ? mode : null;
        row.approvedSessionId = approve ? sessionId : null;
        return true;
      }
    }
    return false;
  }

  @override
  Future<Map<String, Object?>> pollPairing({
    String? deviceCodeHash,
    String? pairingCode,
    required String codeVerifier,
    required String currentMode,
    required bool allowLocalFallback,
  }) async {
    _FakePairingRow? found;
    for (final row in rows.values) {
      final matches = deviceCodeHash != null
          ? row.deviceCodeHash == deviceCodeHash && !row.handoff
          : row.userCode == pairingCode && row.handoff;
      if (matches && row.policyId == policyId && row.expires.isAfter(now)) {
        found = row;
        break;
      }
    }
    if (found == null) throw const AuthReject(404);
    if (!verifyPkce(codeVerifier, found.codeChallenge)) {
      throw const AuthReject(401);
    }
    if (found.status == 'pending') return {'status': 'pending'};
    if (found.status == 'denied') {
      rows.remove(found.deviceCodeHash);
      return {'status': 'denied'};
    }
    rows.remove(found.deviceCodeHash);
    final approvedOwner = found.approvedOwner;
    final scopes = found.approvedScopes;
    if (approvedOwner == null || scopes == null || found.approvedMode == null) {
      throw const AuthReject(401);
    }
    if (currentMode == 'oidc' &&
        !allowLocalFallback &&
        approvedOwner.startsWith('local:')) {
      throw const AuthReject(403);
    }
    return {
      'status': 'approved',
      'token': 'minted-token-${found.userCode}',
      'id': 'minted-id',
      'user': approvedOwner,
      if (found.approvedDisplayName != null)
        'displayName': found.approvedDisplayName,
      'admin': scopes.contains('admin'),
      'scopes': scopes.toList(),
    };
  }
}

void main() {
  final validVerifier = 'a' * 43;
  final validChallenge = _challenge(validVerifier);
  final origin = Uri.parse('https://books.example');

  test('validates device names, challenges, verifiers, and PKCE', () {
    expect(validateDeviceName('  Steam Deck  '), 'Steam Deck');
    for (final bad in ['', '   ', 'a' * 81, 'bad\nname', 'bad\x00name']) {
      expect(
        () => validateDeviceName(bad),
        throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
        reason: bad,
      );
    }

    expect(validateCodeChallenge(validChallenge), validChallenge);
    for (final bad in ['a' * 42, 'a' * 44, '${'a' * 42}=', 'a' * 42 + '+']) {
      expect(
        () => validateCodeChallenge(bad),
        throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
        reason: bad,
      );
    }

    expect(validateCodeVerifier(validVerifier), validVerifier);
    expect(validateCodeVerifier('A_b.c~d-9${'x' * 119}'), hasLength(128));
    for (final bad in ['a' * 42, 'a' * 129, '${'a' * 42}/']) {
      expect(
        () => validateCodeVerifier(bad),
        throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
        reason: bad,
      );
    }

    expect(verifyPkce(validVerifier, validChallenge), isTrue);
    expect(verifyPkce('b' * 43, validChallenge), isFalse);
    expect(verifyPkce('short', validChallenge), isFalse);
    expect(verifyPkce(validVerifier, 'bad'), isFalse);
  });

  test('generates and normalizes unambiguous XXXX-XXXX user codes', () {
    final pattern = RegExp(
      r'^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}$',
    );
    for (var i = 0; i < 100; i++) {
      final code = generateUserCode();
      expect(pattern.hasMatch(code), isTrue, reason: code);
      expect(code, isNot(contains('0')));
      expect(code, isNot(contains('1')));
      expect(code, isNot(contains('I')));
      expect(code, isNot(contains('O')));
    }

    expect(normalizeUserCode('  ab23 cd45 '), 'AB23-CD45');
    expect(normalizeUserCode('ab23-cd45'), 'AB23-CD45');
    for (final bad in ['AB23-CD4', 'AB23-CD456', '0000-0000', 'IIII-OOOO']) {
      expect(
        () => normalizeUserCode(bad),
        throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
        reason: bad,
      );
    }
  });

  test('device pairing start -> authorize -> atomic poll flow', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);

    final started = await service.start(
      deviceName: '  Desktop  ',
      codeChallenge: validChallenge,
      origin: origin,
    );
    final deviceCode = started['deviceCode'] as String;
    final userCode = started['userCode'] as String;
    expect(started['verificationUri'], 'https://books.example/?pair=1');
    expect(started['expiresIn'], 300);
    expect(started['interval'], 2);
    // Plaintext deviceCode must never be stored as the map key.
    expect(store.rows.containsKey(deviceCode), isFalse);
    expect(
      store.rows.containsKey(authDigest(deviceCode).toString()),
      isTrue,
    );

    // Must provide exactly one of deviceCode or pairingCode.
    await expectLater(
      service.poll(
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
    );
    await expectLater(
      service.poll(
        deviceCode: deviceCode,
        pairingCode: userCode,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 400)),
    );

    // Wrong PKCE verifier returns 401 without revealing or consuming pending row.
    await expectLater(
      service.poll(
        deviceCode: deviceCode,
        codeVerifier: 'b' * 43,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );
    expect(store.rows, hasLength(1));

    // Pending poll returns pending and keeps row.
    expect(
      await service.poll(
        deviceCode: deviceCode,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      {'status': 'pending'},
    );
    expect(store.rows, hasLength(1));

    // Normal userCode cannot be polled as a handoff pairingCode.
    await expectLater(
      service.poll(
        pairingCode: userCode,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );

    // Approve using lowercase code without hyphen.
    final decision = await service.authorize(
      userCode: userCode.toLowerCase().replaceAll('-', ' '),
      approve: true,
      owner: 'oidc:abc',
      scopes: {'library.read', 'admin'},
      mode: 'oidc',
      sessionId: 'sess-1',
    );
    expect(decision, {'ok': true, 'status': 'approved'});

    // Cannot re-authorize an already decided row.
    await expectLater(
      service.authorize(
        userCode: userCode,
        approve: false,
        owner: 'oidc:other',
        scopes: {'library.read'},
        mode: 'oidc',
        sessionId: 'sess-2',
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );

    // Wrong verifier still gets 401 on approved row without consuming it.
    await expectLater(
      service.poll(
        deviceCode: deviceCode,
        codeVerifier: 'b' * 43,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );

    // Correct verifier atomically consumes and mints token.
    final approved = await service.poll(
      deviceCode: deviceCode,
      codeVerifier: validVerifier,
      currentMode: 'oidc',
      allowLocalFallback: false,
    );
    expect(approved['status'], 'approved');
    expect(approved['token'], isNotEmpty);
    expect(approved['user'], 'oidc:abc');
    expect(approved['admin'], isTrue);
    expect(store.rows, isEmpty);

    // Replay fails with 404.
    await expectLater(
      service.poll(
        deviceCode: deviceCode,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );
  });

  test('denied pairing returns denied and deletes row after PKCE check', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);
    final started = await service.start(
      deviceName: 'Phone',
      codeChallenge: validChallenge,
      origin: origin,
    );
    final deviceCode = started['deviceCode'] as String;
    final userCode = started['userCode'] as String;

    await service.authorize(
      userCode: userCode,
      approve: false,
      owner: 'oidc:abc',
      scopes: {'library.read'},
      mode: 'oidc',
      sessionId: 'sess-1',
    );
    await expectLater(
      service.poll(
        deviceCode: deviceCode,
        codeVerifier: 'b' * 43,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 401)),
    );
    expect(
      await service.poll(
        deviceCode: deviceCode,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      {'status': 'denied'},
    );
    expect(store.rows, isEmpty);
  });

  test('handoff pairing expires in 60s and is isolated from normal flow', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);
    final handoff = await service.createHandoff(
      deviceName: 'Laptop',
      codeChallenge: validChallenge,
      owner: 'external:alice',
      scopes: {'library.read'},
      mode: 'external',
    );
    final pairingCode = handoff['pairingCode'] as String;
    expect(handoff['expiresIn'], 60);

    // Handoff row cannot be modified via authorize().
    await expectLater(
      service.authorize(
        userCode: pairingCode,
        approve: false,
        owner: 'external:mallory',
        scopes: {'library.read'},
        mode: 'external',
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );

    // Expires after 60s.
    store.now = store.now.add(const Duration(seconds: 60));
    await expectLater(
      service.poll(
        pairingCode: pairingCode,
        codeVerifier: validVerifier,
        currentMode: 'external',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );

    // Fresh handoff can be polled once with pairingCode + PKCE.
    final second = await service.createHandoff(
      deviceName: 'Laptop',
      codeChallenge: validChallenge,
      owner: 'external:alice',
      scopes: {'library.read'},
      mode: 'external',
    );
    final consumed = await service.poll(
      pairingCode: second['pairingCode'] as String,
      codeVerifier: validVerifier,
      currentMode: 'external',
      allowLocalFallback: false,
    );
    expect(consumed['status'], 'approved');
    expect(consumed['user'], 'external:alice');
    expect(consumed['admin'], isFalse);
  });

  test('rejects cross-policy authorize and poll after policy rotation', () async {
    final store = _InMemoryPairingStore(policyId: 'policy-old');
    final service = DevicePairingService(store);
    final started = await service.start(
      deviceName: 'Deck',
      codeChallenge: validChallenge,
      origin: origin,
    );
    final handoff = await service.createHandoff(
      deviceName: 'Laptop',
      codeChallenge: validChallenge,
      owner: 'oidc:alice',
      scopes: {'library.read'},
      mode: 'oidc',
      sessionId: 'sess-old',
    );

    store.policyId = 'policy-new';
    await expectLater(
      service.authorize(
        userCode: started['userCode'] as String,
        approve: true,
        owner: 'oidc:alice',
        scopes: {'library.read'},
        mode: 'oidc',
        sessionId: 'sess-new',
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );
    await expectLater(
      service.poll(
        deviceCode: started['deviceCode'] as String,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );
    await expectLater(
      service.poll(
        pairingCode: handoff['pairingCode'] as String,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );
  });

  test('oidc without local fallback rejects and deletes approved local pairing', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);
    final started = await service.start(
      deviceName: 'Deck',
      codeChallenge: validChallenge,
      origin: origin,
    );
    await service.authorize(
      userCode: started['userCode'] as String,
      approve: true,
      owner: 'local:admin',
      scopes: {'library.read', 'admin'},
      mode: 'oidc',
      sessionId: 'sess-local',
    );

    await expectLater(
      service.poll(
        deviceCode: started['deviceCode'] as String,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: false,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 403)),
    );
    expect(store.rows, isEmpty);
    await expectLater(
      service.poll(
        deviceCode: started['deviceCode'] as String,
        codeVerifier: validVerifier,
        currentMode: 'oidc',
        allowLocalFallback: true,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 404)),
    );

    // When local fallback is enabled, approved local pairing succeeds.
    final allowed = await service.start(
      deviceName: 'Deck',
      codeChallenge: validChallenge,
      origin: origin,
    );
    await service.authorize(
      userCode: allowed['userCode'] as String,
      approve: true,
      owner: 'local:admin',
      scopes: {'library.read', 'admin'},
      mode: 'oidc',
      sessionId: 'sess-local-2',
    );
    final result = await service.poll(
      deviceCode: allowed['deviceCode'] as String,
      codeVerifier: validVerifier,
      currentMode: 'oidc',
      allowLocalFallback: true,
    );
    expect(result['status'], 'approved');
    expect(result['user'], 'local:admin');
  });

  test('start enforces pending row cap with 429', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);
    for (var i = 0; i < devicePairingMaxPending; i++) {
      store.rows['h$i'] = _FakePairingRow(
        deviceCodeHash: 'h$i',
        userCode: 'CODE-$i',
        codeChallenge: validChallenge,
        deviceName: 'd',
        handoff: false,
        status: 'pending',
        policyId: store.policyId,
        expires: store.now.add(const Duration(minutes: 5)),
      );
    }
    await expectLater(
      service.start(
        deviceName: 'Overflow',
        codeChallenge: validChallenge,
        origin: origin,
      ),
      throwsA(isA<AuthReject>().having((e) => e.status, 'status', 429)),
    );
  });

  test('threads displayName through authorize and createHandoff into poll response', () async {
    final store = _InMemoryPairingStore();
    final service = DevicePairingService(store);
    final started = await service.start(
      deviceName: 'iPad',
      codeChallenge: validChallenge,
      origin: origin,
    );
    await service.authorize(
      userCode: started['userCode'] as String,
      approve: true,
      owner: 'oidc:abc',
      displayName: 'alice',
      scopes: {'library.read', 'admin'},
      mode: 'oidc',
      sessionId: 'sess-1',
    );
    final polled = await service.poll(
      deviceCode: started['deviceCode'] as String,
      codeVerifier: validVerifier,
      currentMode: 'oidc',
      allowLocalFallback: false,
    );
    expect(polled['status'], 'approved');
    expect(polled['user'], 'oidc:abc');
    expect(polled['displayName'], 'alice');

    final handoff = await service.createHandoff(
      deviceName: 'Deck',
      codeChallenge: validChallenge,
      owner: 'oidc:abc',
      displayName: 'alice',
      scopes: {'library.read'},
      mode: 'oidc',
      sessionId: 'sess-2',
    );
    final handoffPolled = await service.poll(
      pairingCode: handoff['pairingCode'] as String,
      codeVerifier: validVerifier,
      currentMode: 'oidc',
      allowLocalFallback: false,
    );
    expect(handoffPolled['status'], 'approved');
    expect(handoffPolled['displayName'], 'alice');
  });
}
