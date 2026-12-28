import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../../filesystem/random_token.dart';
import '../../filesystem/safe_filesystem.dart';
import '../domain/manifest.dart';
import '../domain/types.dart';

class ExtensionSecretStore {
  ExtensionSecretStore({required this.root, this.secretKey, AesGcm? cipher})
    : cipher = cipher ?? _defaultCipher;

  static final _defaultCipher = AesGcm.with256bits();

  final Directory root;
  final SecretKey? secretKey;
  final AesGcm cipher;

  File extensionFile(String id, String suffix) {
    if (!extensionIdPattern.hasMatch(id)) {
      throw const FormatException('Invalid extension ID');
    }
    return File(path.join(root.path, '$id.$suffix'));
  }

  File secretFile(String id, {String accountId = defaultStoreAccountId}) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    return accountId == defaultStoreAccountId
        ? extensionFile(id, 'secret')
        : extensionFile(id, 'acct-$accountId.secret');
  }

  File sessionFile(String id, {String accountId = defaultStoreAccountId}) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    return accountId == defaultStoreAccountId
        ? extensionFile(id, 'session')
        : extensionFile(id, 'acct-$accountId.session');
  }

  File purchasesFile(String id, {String accountId = defaultStoreAccountId}) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    return accountId == defaultStoreAccountId
        ? extensionFile(id, 'purchases')
        : extensionFile(id, 'acct-$accountId.purchases');
  }

  RegExp _accountFilePattern(
    String id,
    String suffix, {
    bool includeDefault = true,
  }) {
    final escaped = RegExp.escape(id);
    final escapedSuffix = RegExp.escape(suffix);
    final pattern = includeDefault
        ? '^$escaped(?:\\.acct-([a-z0-9][a-z0-9-]{0,31}))?\\.$escapedSuffix\$'
        : '^$escaped\\.acct-([a-z0-9][a-z0-9-]{0,31})\\.$escapedSuffix\$';
    return RegExp(pattern);
  }

  List<String> extractSecretAccountIds(String id, Iterable<String> fileNames) {
    if (!extensionIdPattern.hasMatch(id)) {
      throw const FormatException('Invalid extension ID');
    }
    final secondaryPattern = _accountFilePattern(
      id,
      'secret',
      includeDefault: false,
    );
    final accounts = <String>[];
    for (final name in fileNames) {
      if (name == '$id.secret') {
        accounts.add(defaultStoreAccountId);
      } else if (secondaryPattern.firstMatch(name) case final match?) {
        final accountId = match[1]!;
        if (accountId != defaultStoreAccountId) {
          accounts.add(accountId);
        }
      }
    }
    accounts.sort();
    return accounts;
  }

  Future<List<String>> listSecretAccountIds(String id) async {
    if (!extensionIdPattern.hasMatch(id)) {
      throw const FormatException('Invalid extension ID');
    }
    if (!await root.exists()) return const [];
    final fileNames = <String>[];
    await for (final entry in root.list(followLinks: false)) {
      fileNames.add(path.basename(entry.path));
    }
    return extractSecretAccountIds(id, fileNames);
  }

  Future<void> persistJson(File file, Json data) =>
      writeFileAtomic(file, jsonEncode(data), stagedName: 'metadata');

  Future<void> saveInstallation(File file, Json data) => persistJson(file, {
    ...data,
    'generation': randomBase64UrlToken(24, false),
  });

  /// Reads and decrypts an AES-256-GCM envelope using [aad], returning both
  /// the decoded plaintext and raw concatenated ciphertext bytes.
  Future<({String plaintext, List<int> sealed})?> readSealedWithBytes(
    File file, {
    required List<int> aad,
  }) async {
    if (!await file.exists()) return null;
    if (secretKey == null) throw StateError('No secret key');
    final encrypted = jsonDecode(await file.readAsString()) as Json;
    final sealed = base64Decode(encrypted['value'] as String);
    final box = SecretBox.fromConcatenation(
      sealed,
      nonceLength: 12,
      macLength: 16,
    );
    return (
      plaintext: utf8.decode(
        await cipher.decrypt(box, secretKey: secretKey!, aad: aad),
      ),
      sealed: sealed,
    );
  }

  /// Reads and decrypts an AES-256-GCM envelope using [aad].
  Future<String?> readSealed(File file, {required List<int> aad}) async =>
      (await readSealedWithBytes(file, aad: aad))?.plaintext;

  /// Encrypts [plaintext] with AES-256-GCM bound to [aad] and writes it
  /// atomically to [file], returning the raw concatenated ciphertext bytes.
  Future<List<int>> writeSealed(
    File file,
    String plaintext, {
    required List<int> aad,
  }) async {
    if (secretKey == null) throw StateError('No extension secret key');
    final box = await cipher.encrypt(
      utf8.encode(plaintext),
      secretKey: secretKey!,
      aad: aad,
    );
    final sealed = box.concatenation();
    await persistJson(file, {'value': base64Encode(sealed)});
    return sealed;
  }

  // A reviewed manifest alone cannot distinguish two installs of the same
  // release. Include the server-generated generation, account registry digest,
  // and every encrypted credential digest, which change even when the same
  // value is entered twice. Keep this marker separate from the stable AAD for
  // stored secrets.
  Future<({String revision, bool configured})> reviewInstallation(
    Json data, {
    String? accountsDigest,
    List<String>? secretAccountIds,
  }) async {
    final id = data['id'] as String;
    final accountIds = secretAccountIds ?? await listSecretAccountIds(id);
    final secretDigests = <List<String>>[];
    for (final accountId in accountIds) {
      final file = secretFile(id, accountId: accountId);
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      if (type != FileSystemEntityType.file) {
        throw StateError('Invalid extension credential file');
      }
      final digest = (await sha256.bind(file.openRead()).first).toString();
      secretDigests.add([accountId, digest]);
    }
    final revision = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              data['approval'],
              data['generation'],
              data['enabled'],
              accountsDigest,
              secretDigests,
            ]),
          ),
        )
        .toString();
    return (
      revision: revision,
      configured: secretDigests.isNotEmpty && secretKey != null,
    );
  }

  List<int> secretContext(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    return utf8.encode(
      jsonEncode(
        accountId == defaultStoreAccountId
            ? [data['id'], data['repository'], data['authHost']]
            : [data['id'], data['repository'], data['authHost'], accountId],
      ),
    );
  }

  Future<String?> readCredential(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) => readSealed(
    secretFile(data['id'] as String, accountId: accountId),
    aad: secretContext(data, accountId: accountId),
  );

  List<int> _sessionContext(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) {
    if (!isValidStoreAccountId(accountId)) {
      throw const FormatException('Invalid store account ID');
    }
    return utf8.encode(
      jsonEncode(
        accountId == defaultStoreAccountId
            ? ['session', data['id'], data['repository'], data['authHost']]
            : [
                'session',
                data['id'],
                data['repository'],
                data['authHost'],
                accountId,
              ],
      ),
    );
  }

  Future<Json?> readSession(
    Json data, {
    String accountId = defaultStoreAccountId,
  }) async {
    if (secretKey == null) return null;
    try {
      final raw = await readSealed(
        sessionFile(data['id'] as String, accountId: accountId),
        aad: _sessionContext(data, accountId: accountId),
      );
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      return decoded is Json ? decoded : null;
    } on Object {
      // Treat corrupt or rotated session caches as absent so the server
      // silently re-authenticates rather than bricking the account.
      return null;
    }
  }

  Future<void> writeSession(
    Json data,
    Json session, {
    String accountId = defaultStoreAccountId,
  }) => writeSealed(
    sessionFile(data['id'] as String, accountId: accountId),
    jsonEncode(session),
    aad: _sessionContext(data, accountId: accountId),
  );

  Future<void> deleteSession(
    String id, {
    String accountId = defaultStoreAccountId,
  }) async {
    final file = sessionFile(id, accountId: accountId);
    if (await file.exists()) await file.delete();
  }

  Future<void> _deleteAllSessions(String id) =>
      deleteAccountFiles(id, 'session');

  Future<void> writeCredential(
    Json data,
    String credential, {
    String accountId = defaultStoreAccountId,
    Future<void> Function()? beforePersist,
    bool preserveSession = false,
  }) async {
    if (secretKey == null) throw StateError('No extension secret key');
    final id = data['id'] as String;
    final file = secretFile(id, accountId: accountId);
    await beforePersist?.call();
    await writeSealed(
      file,
      credential,
      aad: secretContext(data, accountId: accountId),
    );
    if (!preserveSession) {
      await deleteSession(id, accountId: accountId);
    }
  }

  Future<void> deleteCredential(
    String id, {
    String accountId = defaultStoreAccountId,
  }) async {
    final file = secretFile(id, accountId: accountId);
    if (await file.exists()) await file.delete();
    await deleteSession(id, accountId: accountId);
  }

  Future<void> deleteAccountFiles(String id, String suffix) async {
    if (!extensionIdPattern.hasMatch(id)) {
      throw const FormatException('Invalid extension ID');
    }
    if (!await root.exists()) return;
    final pattern = _accountFilePattern(id, suffix);
    await for (final entry in root.list(followLinks: false)) {
      if (entry is File && pattern.hasMatch(path.basename(entry.path))) {
        await entry.delete();
      }
    }
  }

  Future<void> deleteAllCredentials(String id) async {
    await deleteAccountFiles(id, 'secret');
    await _deleteAllSessions(id);
  }
}
