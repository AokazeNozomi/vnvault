import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:serverpod/serverpod.dart';

import '../random_token.dart';

const readerScopes = {
  'library.read',
  'library.download',
  'sessions.control',
  'saves.write',
};
const adminScopes = {...readerScopes, 'admin'};

Set<String> authCsv(String? value) =>
    value?.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet() ??
    {};

final class AuthReject implements Exception {
  const AuthReject(this.status);
  final int status;
}

Digest authDigest(String text) => sha256.convert(utf8.encode(text));
bool authMatches(String a, String b) => authDigest(a) == authDigest(b);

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
  if (allowed.isNotEmpty && allowed.intersection(groups).isEmpty) {
    throw const AuthReject(403);
  }
  return admins.intersection(groups).isEmpty ? readerScopes : adminScopes;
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

class AuthStore {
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
      mode text NOT NULL, label text NOT NULL, scopes text NOT NULL,
      created_at timestamptz NOT NULL DEFAULT now(), expires timestamptz)''');
    await query('''CREATE TABLE IF NOT EXISTS vv_signin(
      state_hash text PRIMARY KEY, binding_hash text NOT NULL, nonce text NOT NULL,
      verifier text NOT NULL, expires timestamptz NOT NULL)''');
    await query('DELETE FROM vv_signin WHERE expires<=now()');
    await query('DELETE FROM vv_access WHERE expires<=now()');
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

  Future<({String id, String token})> issue(
    String owner,
    String mode,
    Set<String> scopes, {
    String? name,
    String? verifiedHash,
    String? parentSession,
  }) async {
    final id = randomBase64UrlToken();
    final token = randomBase64UrlToken();
    await query('DELETE FROM vv_access WHERE expires<=now()');
    await session.db.transaction((transaction) async {
      // Serialize issuance with password changes and session revocation.
      // A verification that began before rotation cannot mint new keys later.
      if (mode == 'local') {
        // Lock the admin before the session. Otherwise rotation can take
        // its DELETE snapshot while a new named key is still uncommitted.
        final current = await query(
          name == null
              ? 'SELECT singleton FROM vv_local_admin WHERE password_hash=@hash FOR SHARE'
              : 'SELECT singleton FROM vv_local_admin FOR SHARE',
          {if (name == null) 'hash': verifiedHash!},
          transaction,
        );
        if (current.isEmpty) throw const AuthReject(401);
      }
      if (name != null && mode != 'external') {
        final active = await query(
          '''SELECT id FROM vv_access WHERE owner=@owner AND id=@id
          AND mode=@mode AND expires>now() FOR SHARE''',
          {'owner': owner, 'id': parentSession!, 'mode': policyId},
          transaction,
        );
        if (active.isEmpty) throw const AuthReject(401);
      }
      await query(
        '''INSERT INTO vv_access(token_hash,id,owner,mode,label,scopes,expires)
      VALUES(@hash,@id,@owner,@mode,@label,@scopes,
        CASE WHEN @browser THEN now()+interval '12 hours' ELSE NULL END)''',
        {
          'hash': authDigest(token).toString(),
          'id': id,
          'owner': owner,
          'mode': policyId,
          'label': name ?? '',
          'scopes': scopes.join(','),
          'browser': name == null,
        },
        transaction,
      );
    });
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

  // An active administrator can remove abandoned keys, including credentials
  // from inactive configurations that might otherwise revive after rollback.
  Future<List<AuthRow>> keys() async {
    final rows = await query(
      '''SELECT id,owner,mode,label,created_at,scopes FROM vv_access
      WHERE expires IS NULL ORDER BY created_at''',
    );
    return [
      for (final row in rows)
        {
          'id': row['id'],
          'name': row['label'],
          'owner': row['owner'],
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

  Future<void> saveState(
    String state,
    String browser,
    String verifier,
    String nonce,
  ) async {
    await session.db.transaction((transaction) async {
      await query('LOCK TABLE vv_signin IN EXCLUSIVE MODE', {}, transaction);
      await query(
        'DELETE FROM vv_signin WHERE expires<=now()',
        {},
        transaction,
      );
      final rows = await query(
        '''INSERT INTO vv_signin(state_hash,binding_hash,verifier,nonce,expires)
        SELECT @state,@browser,@verifier,@nonce,now()+interval '5 minutes'
        WHERE (SELECT count(*) FROM vv_signin)<1000 RETURNING state_hash''',
        {
          'state': authDigest('$policyId:$state').toString(),
          'browser': authDigest(browser).toString(),
          'verifier': verifier,
          'nonce': nonce,
        },
        transaction,
      );
      if (rows.isEmpty) throw const AuthReject(429);
    });
  }

  Future<AuthRow> takeState(String state, String browser) async {
    final rows = await query(
      '''DELETE FROM vv_signin WHERE state_hash=@state AND binding_hash=@browser
      AND expires>now() RETURNING nonce,verifier''',
      {
        'state': authDigest('$policyId:$state').toString(),
        'browser': authDigest(browser).toString(),
      },
    );
    if (rows.isEmpty) throw const AuthReject(401);
    return rows.single;
  }
}
