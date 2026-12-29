import 'dart:convert';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:serverpod/serverpod.dart';

import '../filesystem/random_token.dart';
import 'device_pairing.dart';
import 'http_auth.dart';
import 'oidc.dart';

const _readerScopes = {
  'library.read',
  'library.download',
  'sessions.control',
  'saves.write',
};
const adminScopes = {..._readerScopes, 'admin'};

String? authOneHeader(Request request, String name) {
  final values = request.headers[name];
  if (values == null) return null;
  if (values.length != 1) throw const AuthReject(400);
  return values.single;
}

String? authCookie(Request request, String name) {
  String? result;
  for (final line in request.headers['cookie'] ?? const <String>[]) {
    for (final pair in line.split(';')) {
      final field = pair.trim();
      if (field.startsWith('$name=')) {
        if (result != null) throw const AuthReject(400);
        result = field.substring(name.length + 1);
      }
    }
  }
  return result;
}

Set<String> identityScopes(
  Set<String> groups,
  Set<String> allowed,
  Set<String> admins,
) {
  final normalizedGroups = groups.map((g) => g.toLowerCase()).toSet();
  final normalizedAllowed = allowed.map((g) => g.toLowerCase()).toSet();
  final normalizedAdmins = admins.map((g) => g.toLowerCase()).toSet();
  if (normalizedAllowed.isNotEmpty &&
      normalizedAllowed.intersection(normalizedGroups).isEmpty) {
    throw const AuthReject(403);
  }
  return normalizedAdmins.intersection(normalizedGroups).isEmpty
      ? _readerScopes
      : adminScopes;
}

Future<String> _passwordDigest(String password, String salt) async {
  final hash =
      await Argon2id(
        parallelism: 1,
        memory: 19456,
        iterations: 2,
        hashLength: 32,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: utf8.encode(salt),
      );
  return base64Url.encode(await hash.extractBytes());
}

int _passwordJobs = 0;
Future<String> _password(String password, String salt) async {
  if (_passwordJobs >= 2) throw const AuthReject(429);
  _passwordJobs++;
  try {
    return await Isolate.run(() => _passwordDigest(password, salt));
  } finally {
    _passwordJobs--;
  }
}

typedef AuthRow = Map<String, dynamic>;

final _displayNameControlChars = RegExp(r'[\x00-\x1f\x7f]');

String? _sanitizeDisplayName(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.replaceAll(_displayNameControlChars, '').trim();
  if (cleaned.isEmpty) return null;
  return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
}

class AuthStore implements OidcStateStore, DevicePairingStore {
  AuthStore(this.session, this.policyId);
  final Session session;
  final String policyId;

  Future<List<AuthRow>> query(
    String sql, [
    Map<String, Object?> args = const {},
    Transaction? transaction,
  ]) async {
    final rows = await session.db.unsafeQuery(
      sql,
      parameters: QueryParameters.named(args),
      transaction: transaction,
    );
    return rows.map((row) => row.toColumnMap()).toList();
  }

  Future<void> initialize() async {
    await query(
      '''CREATE TABLE IF NOT EXISTS vv_local_admin(
      singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
      username text NOT NULL, salt text NOT NULL, password_hash text NOT NULL)''',
    );
    await query('''CREATE TABLE IF NOT EXISTS vv_access(
      token_hash text PRIMARY KEY, id text UNIQUE NOT NULL, owner text NOT NULL,
      display_name text, mode text NOT NULL, label text NOT NULL, scopes text NOT NULL,
      created_at timestamptz NOT NULL DEFAULT now(), expires timestamptz)''');
    await query('ALTER TABLE vv_access ADD COLUMN IF NOT EXISTS display_name text');
    await query('''CREATE TABLE IF NOT EXISTS vv_signin(
      state_hash text PRIMARY KEY, binding_hash text NOT NULL, nonce text NOT NULL,
      verifier text NOT NULL, return_query text, expires timestamptz NOT NULL)''');
    await query('ALTER TABLE vv_signin ADD COLUMN IF NOT EXISTS return_query text');
    await query('''CREATE TABLE IF NOT EXISTS vv_device_pairing(
      device_code_hash text PRIMARY KEY,
      user_code text UNIQUE NOT NULL,
      code_challenge text NOT NULL,
      device_name text NOT NULL,
      handoff boolean NOT NULL DEFAULT false,
      status text NOT NULL CHECK(status IN ('pending','approved','denied')),
      policy_id text NOT NULL DEFAULT '',
      approved_owner text,
      approved_display_name text,
      approved_scopes text,
      approved_mode text,
      approved_session_id text,
      expires timestamptz NOT NULL,
      created_at timestamptz NOT NULL DEFAULT now())''');
    await query(
      "ALTER TABLE vv_device_pairing ADD COLUMN IF NOT EXISTS policy_id text NOT NULL DEFAULT ''",
    );
    await query(
      'ALTER TABLE vv_device_pairing ADD COLUMN IF NOT EXISTS approved_display_name text',
    );
    await query('DELETE FROM vv_signin WHERE expires<=now()');
    await query('DELETE FROM vv_access WHERE expires<=now()');
    await query('DELETE FROM vv_device_pairing WHERE expires<=now()');
  }

  Future<AuthRow?> admin() async =>
      (await query('SELECT * FROM vv_local_admin')).firstOrNull;

  Future<String> setup(String name, String password) async {
    if (await admin() != null) throw const AuthReject(409);
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(name) ||
        password.length < 12 ||
        password.length > 256) {
      throw const AuthReject(400);
    }
    final salt = randomBase64UrlToken();
    final hash = await _password(password, salt);
    final rows = await query(
      '''INSERT INTO vv_local_admin(username,salt,password_hash)
      VALUES(@user,@salt,@hash) ON CONFLICT DO NOTHING RETURNING singleton''',
      {'user': name, 'salt': salt, 'hash': hash},
    );
    if (rows.isEmpty) throw const AuthReject(409);
    return hash;
  }

  Future<String> login(String name, String password) async {
    if (name.length > 64 || password.length > 256) throw const AuthReject(400);
    final row = await admin();
    if (row == null) throw const AuthReject(401);
    final validName = authMatches(name, row['username'] as String);
    final hash = await _password(
      password,
      validName ? row['salt'] as String : randomBase64UrlToken(),
    );
    if (!authMatches(hash, row['password_hash'] as String) || !validName) {
      throw const AuthReject(401);
    }
    return hash;
  }

  Future<String> changePassword(
    String owner,
    String old,
    String password,
  ) async {
    if (password.length < 12 || password.length > 256) {
      throw const AuthReject(400);
    }
    final row = await admin();
    if (row == null || owner != 'local:${row['username']}') {
      throw const AuthReject(403);
    }
    await login(row['username'] as String, old);
    final salt = randomBase64UrlToken();
    final hash = await _password(password, salt);
    await session.db.transaction((transaction) async {
      final updated = await query(
        '''UPDATE vv_local_admin SET salt=@salt,password_hash=@hash
        WHERE password_hash=@old RETURNING singleton''',
        {'salt': salt, 'hash': hash, 'old': row['password_hash']},
        transaction,
      );
      if (updated.isEmpty) throw const AuthReject(409);
      await query('DELETE FROM vv_access WHERE owner=@owner', {
        'owner': owner,
      }, transaction);
    });
    return hash;
  }

  Future<void> setLocalPassword(String name, String password) async {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(name) ||
        password.length < 12 ||
        password.length > 256) {
      throw const AuthReject(400);
    }
    final salt = randomBase64UrlToken();
    final hash = await _password(password, salt);
    await session.db.transaction((transaction) async {
      final existing = (await query(
        'SELECT username FROM vv_local_admin FOR UPDATE',
        {},
        transaction,
      )).firstOrNull;
      if (existing != null) {
        final previousOwner = 'local:${existing['username']}';
        await query('DELETE FROM vv_access WHERE owner=@owner', {
          'owner': previousOwner,
        }, transaction);
      }
      await query(
        '''INSERT INTO vv_local_admin(singleton,username,salt,password_hash)
        VALUES(true,@user,@salt,@hash)
        ON CONFLICT(singleton) DO UPDATE SET
          username=EXCLUDED.username,
          salt=EXCLUDED.salt,
          password_hash=EXCLUDED.password_hash''',
        {'user': name, 'salt': salt, 'hash': hash},
        transaction,
      );
    });
  }

  Future<({String id, String token})> issue(
    String owner,
    String mode,
    Set<String> scopes, {
    String? name,
    String? displayName,
    String? verifiedHash,
    String? parentSession,
    bool skipParentSession = false,
    Transaction? transaction,
  }) async {
    final id = randomBase64UrlToken();
    final token = randomBase64UrlToken();
    final resolvedDisplayName =
        _sanitizeDisplayName(displayName) ??
        (owner.startsWith('local:')
            ? _sanitizeDisplayName(owner.substring(6))
            : owner.startsWith('external:')
            ? _sanitizeDisplayName(owner.substring(9))
            : null);
    if (transaction == null) {
      await query('DELETE FROM vv_access WHERE expires<=now()');
    } else {
      await query('DELETE FROM vv_access WHERE expires<=now()', {}, transaction);
    }
    Future<void> run(Transaction tx) async {
      // Serialize issuance with password changes and session revocation.
      // A verification that began before rotation cannot mint new keys later.
      final usesLocalAdmin =
          mode == 'local' || owner.startsWith('local:') || verifiedHash != null;
      if (usesLocalAdmin) {
        // Lock the admin before the session. Otherwise rotation can take
        // its DELETE snapshot while a new named key is still uncommitted.
        final lockByHash = verifiedHash != null;
        final current = await query(
          lockByHash
              ? 'SELECT singleton FROM vv_local_admin WHERE password_hash=@hash FOR SHARE'
              : 'SELECT singleton FROM vv_local_admin FOR SHARE',
          {if (lockByHash) 'hash': verifiedHash},
          tx,
        );
        if (current.isEmpty) throw const AuthReject(401);
      }
      if (name != null && mode != 'external' && !skipParentSession) {
        if (parentSession == null) throw const AuthReject(401);
        final active = await query(
          '''SELECT id FROM vv_access WHERE owner=@owner AND id=@id
          AND mode=@mode AND expires>now() FOR SHARE''',
          {'owner': owner, 'id': parentSession, 'mode': policyId},
          tx,
        );
        if (active.isEmpty) throw const AuthReject(401);
      }
      await query(
        '''INSERT INTO vv_access(token_hash,id,owner,display_name,mode,label,scopes,expires)
      VALUES(@hash,@id,@owner,@displayName,@mode,@label,@scopes,
        CASE WHEN @browser THEN now()+interval '12 hours' ELSE NULL END)''',
        {
          'hash': authDigest(token).toString(),
          'id': id,
          'owner': owner,
          'displayName': resolvedDisplayName,
          'mode': policyId,
          'label': name ?? '',
          'scopes': scopes.join(','),
          'browser': name == null,
        },
        tx,
      );
    }

    if (transaction != null) {
      await run(transaction);
    } else {
      await session.db.transaction(run);
    }
    return (id: id, token: token);
  }

  Future<AuthenticationInfo?> lookup(
    String token, {
    required bool browser,
  }) async {
    if (token.length != 43) return null;
    final row = (await query(
      '''SELECT owner,scopes,id FROM vv_access WHERE token_hash=@hash AND mode=@mode
      AND ((expires IS NULL AND NOT @browser) OR (expires>now() AND @browser))''',
      {
        'hash': authDigest(token).toString(),
        'mode': policyId,
        'browser': browser,
      },
    )).firstOrNull;
    if (row == null) return null;
    return AuthenticationInfo(
      row['owner'] as String,
      authCsv(row['scopes'] as String).map(Scope.new).toSet(),
      authId: row['id'] as String,
    );
  }

  Future<void> logout(String? token) async {
    if (token != null) {
      await query(
        'DELETE FROM vv_access WHERE token_hash=@hash AND expires IS NOT NULL',
        {'hash': authDigest(token).toString()},
      );
    }
  }

  Future<String?> displayNameFor(AuthenticationInfo identity) async {
    final owner = identity.userIdentifier;
    if (owner.startsWith('local:')) {
      return _sanitizeDisplayName(owner.substring(6));
    }
    if (owner.startsWith('external:')) {
      return _sanitizeDisplayName(owner.substring(9));
    }
    final authId = identity.authId;
    if (const {'environment', 'host', 'proxy'}.contains(authId)) {
      return null;
    }
    final row = (await query(
      'SELECT display_name FROM vv_access WHERE id=@id',
      {'id': authId},
    )).firstOrNull;
    return _sanitizeDisplayName(row?['display_name'] as String?);
  }

  // An active administrator can remove abandoned keys, including credentials
  // from inactive configurations that might otherwise revive after rollback.
  Future<List<AuthRow>> keys() async {
    final rows = await query(
      '''SELECT id,owner,display_name,mode,label,created_at,scopes FROM vv_access
      WHERE expires IS NULL ORDER BY created_at''',
    );
    return [
      for (final row in rows)
        {
          'id': row['id'],
          'name': row['label'],
          'owner': row['owner'],
          'displayName': row['display_name'],
          'active': row['mode'] == policyId,
          'scopes': (row['scopes'] as String).split(','),
          'createdAt': (row['created_at'] as DateTime)
              .toUtc()
              .toIso8601String(),
        },
    ];
  }

  Future<void> revoke(String id) async {
    await query('DELETE FROM vv_access WHERE id=@id AND expires IS NULL', {
      'id': id,
    });
  }

  Future<bool> revokeSelf(String id, String policyId) async {
    final rows = await query(
      '''DELETE FROM vv_access
      WHERE id=@id AND mode=@mode AND expires IS NULL
      RETURNING id''',
      {'id': id, 'mode': policyId},
    );
    return rows.isNotEmpty;
  }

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
    return session.db.transaction((transaction) async {
      await query(
        'LOCK TABLE vv_device_pairing IN EXCLUSIVE MODE',
        {},
        transaction,
      );
      await query(
        'DELETE FROM vv_device_pairing WHERE expires<=now()',
        {},
        transaction,
      );
      final countRow = (await query(
        'SELECT count(*) AS total FROM vv_device_pairing',
        {},
        transaction,
      )).single;
      final total = countRow['total'] as int;
      if (total >= devicePairingMaxPending) {
        throw const AuthReject(429);
      }
      final rows = await query(
        '''INSERT INTO vv_device_pairing(
          device_code_hash,user_code,code_challenge,device_name,handoff,status,
          policy_id,approved_owner,approved_display_name,approved_scopes,
          approved_mode,approved_session_id,expires)
        VALUES(
          @deviceCodeHash,@userCode,@codeChallenge,@deviceName,@handoff,@status,
          @policyId,@approvedOwner,@approvedDisplayName,@approvedScopes,
          @approvedMode,@approvedSessionId,now()+make_interval(secs => @ttl))
        ON CONFLICT(user_code) DO NOTHING
        RETURNING device_code_hash''',
        {
          'deviceCodeHash': deviceCodeHash,
          'userCode': userCode,
          'codeChallenge': codeChallenge,
          'deviceName': deviceName,
          'handoff': handoff,
          'status': status,
          'policyId': policyId,
          'approvedOwner': approvedOwner,
          'approvedDisplayName': _sanitizeDisplayName(approvedDisplayName),
          'approvedScopes': approvedScopes?.join(','),
          'approvedMode': approvedMode,
          'approvedSessionId': approvedSessionId,
          'ttl': ttlSeconds,
        },
        transaction,
      );
      return rows.isNotEmpty;
    });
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
    final rows = await query(
      '''UPDATE vv_device_pairing
      SET status=@status,
          approved_owner=@owner,
          approved_display_name=@displayName,
          approved_scopes=@scopes,
          approved_mode=@mode,
          approved_session_id=@sessionId
      WHERE user_code=@userCode
        AND policy_id=@policyId
        AND status='pending'
        AND handoff=false
        AND expires>now()
      RETURNING device_code_hash''',
      {
        'status': approve ? 'approved' : 'denied',
        'owner': approve ? owner : null,
        'displayName': approve ? _sanitizeDisplayName(displayName) : null,
        'scopes': approve ? scopes.join(',') : null,
        'mode': approve ? mode : null,
        'sessionId': approve ? sessionId : null,
        'userCode': userCode,
        'policyId': policyId,
      },
    );
    return rows.isNotEmpty;
  }

  @override
  Future<Map<String, Object?>> pollPairing({
    String? deviceCodeHash,
    String? pairingCode,
    required String codeVerifier,
    required String currentMode,
    required bool allowLocalFallback,
  }) async {
    final (result, rejectStatus) = await session.db.transaction<
      (Map<String, Object?>?, int?)
    >((transaction) async {
      final rows = deviceCodeHash != null
          ? await query(
              '''SELECT * FROM vv_device_pairing
              WHERE device_code_hash=@hash AND policy_id=@policyId
                AND handoff=false AND expires>now()
              FOR UPDATE''',
              {'hash': deviceCodeHash, 'policyId': policyId},
              transaction,
            )
          : await query(
              '''SELECT * FROM vv_device_pairing
              WHERE user_code=@code AND policy_id=@policyId
                AND handoff=true AND expires>now()
              FOR UPDATE''',
              {'code': pairingCode!, 'policyId': policyId},
              transaction,
            );
      final row = rows.firstOrNull;
      if (row == null) throw const AuthReject(404);
      if (!verifyPkce(codeVerifier, row['code_challenge'] as String)) {
        throw const AuthReject(401);
      }
      final status = row['status'] as String;
      final pk = row['device_code_hash'] as String;
      if (status == 'pending') {
        return ({'status': 'pending'}, null);
      }
      if (status == 'denied') {
        await query(
          'DELETE FROM vv_device_pairing WHERE device_code_hash=@pk AND policy_id=@policyId',
          {'pk': pk, 'policyId': policyId},
          transaction,
        );
        return ({'status': 'denied'}, null);
      }
      final deleted = (await query(
        '''DELETE FROM vv_device_pairing
        WHERE device_code_hash=@pk AND policy_id=@policyId
          AND status='approved' AND expires>now()
        RETURNING device_name,approved_owner,approved_display_name,approved_scopes,approved_mode,approved_session_id''',
        {'pk': pk, 'policyId': policyId},
        transaction,
      )).firstOrNull;
      if (deleted == null) throw const AuthReject(404);
      final approvedOwner = deleted['approved_owner'] as String?;
      final approvedDisplayName = _sanitizeDisplayName(
        deleted['approved_display_name'] as String?,
      );
      final approvedScopesRaw = deleted['approved_scopes'] as String?;
      final approvedMode = deleted['approved_mode'] as String?;
      final approvedSessionId = deleted['approved_session_id'] as String?;
      if (approvedOwner == null ||
          approvedScopesRaw == null ||
          approvedMode == null) {
        throw const AuthReject(401);
      }
      if (currentMode == 'oidc' &&
          !allowLocalFallback &&
          approvedOwner.startsWith('local:')) {
        // Return normally so the DELETE commits and permanently clears the
        // disallowed approval instead of rolling back on AuthReject.
        return (null, 403);
      }
      final scopes = authCsv(approvedScopesRaw);
      final issued = await issue(
        approvedOwner,
        currentMode,
        scopes,
        name: deleted['device_name'] as String,
        displayName: approvedDisplayName,
        parentSession: approvedMode == 'external' ? null : approvedSessionId,
        transaction: transaction,
      );
      return (
        {
          'status': 'approved',
          'token': issued.token,
          'id': issued.id,
          'user': approvedOwner,
          'displayName': ?approvedDisplayName,
          'admin': scopes.contains('admin'),
          'scopes': scopes.toList(),
        },
        null,
      );
    });
    if (rejectStatus != null) throw AuthReject(rejectStatus);
    return result!;
  }

  @override
  Future<void> saveState(
    String state,
    String browser,
    String verifier,
    String nonce, {
    String? returnQuery,
  }) async {
    await session.db.transaction((transaction) async {
      await query('LOCK TABLE vv_signin IN EXCLUSIVE MODE', {}, transaction);
      await query(
        'DELETE FROM vv_signin WHERE expires<=now()',
        {},
        transaction,
      );
      final rows = await query(
        '''INSERT INTO vv_signin(state_hash,binding_hash,verifier,nonce,return_query,expires)
        SELECT @state,@browser,@verifier,@nonce,@returnQuery,now()+interval '5 minutes'
        WHERE (SELECT count(*) FROM vv_signin)<1000 RETURNING state_hash''',
        {
          'state': authDigest('$policyId:$state').toString(),
          'browser': authDigest(browser).toString(),
          'verifier': verifier,
          'nonce': nonce,
          'returnQuery': returnQuery,
        },
        transaction,
      );
      if (rows.isEmpty) throw const AuthReject(429);
    });
  }

  @override
  Future<AuthRow> takeState(String state, String browser) async {
    final rows = await query(
      '''DELETE FROM vv_signin WHERE state_hash=@state AND binding_hash=@browser
      AND expires>now() RETURNING nonce,verifier,return_query''',
      {
        'state': authDigest('$policyId:$state').toString(),
        'browser': authDigest(browser).toString(),
      },
    );
    if (rows.isEmpty) throw const AuthReject(401);
    return rows.single;
  }
}
