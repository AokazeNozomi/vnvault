import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'manifest.dart';
import 'runner.dart';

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
    return File(p.join(root.path, '$id.$suffix'));
  }

  Future<void> persistJson(File file, Json data) async {
    await root.create(recursive: true);
    final temp = await root.createTemp('write-');
    final staged = File(p.join(temp.path, 'metadata'));
    try {
      await staged.writeAsString(jsonEncode(data), flush: true);
      await staged.rename(file.path);
    } finally {
      if (await staged.exists()) await staged.delete();
      await temp.delete();
    }
  }

  Future<void> saveInstallation(File file, Json data) {
    final random = Random.secure();
    return persistJson(file, {
      ...data,
      'generation': base64Url.encode(
        List.generate(24, (_) => random.nextInt(256)),
      ),
    });
  }

  // A reviewed manifest alone cannot distinguish two installs of the same
  // release. Include the server-generated generation and encrypted credential
  // bytes, which change even when the same value is entered twice. Keep this
  // marker separate from the stable authenticated data for stored secrets.
  Future<({String revision, bool configured})> reviewInstallation(
    Json data,
  ) async {
    final file = extensionFile(data['id'] as String, 'secret');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    final digest = switch (type) {
      FileSystemEntityType.notFound => null,
      FileSystemEntityType.file =>
        (await sha256.bind(file.openRead()).first).toString(),
      _ => throw StateError('Invalid extension credential file'),
    };
    final revision = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              data['approval'],
              data['generation'],
              data['enabled'],
              digest,
            ]),
          ),
        )
        .toString();
    return (
      revision: revision,
      configured: digest != null && secretKey != null,
    );
  }

  List<int> secretContext(Json data) => utf8.encode(
    jsonEncode([data['id'], data['repository'], data['authHost']]),
  );

  Future<String?> readCredential(Json data) async {
    final id = data['id'] as String;
    final file = extensionFile(id, 'secret');
    if (!await file.exists()) return null;
    if (secretKey == null) throw StateError('No secret key');
    final encrypted = jsonDecode(await file.readAsString()) as Json;
    final box = SecretBox.fromConcatenation(
      base64Decode(encrypted['value'] as String),
      nonceLength: 12,
      macLength: 16,
    );
    return utf8.decode(
      await cipher.decrypt(
        box,
        secretKey: secretKey!,
        aad: secretContext(data),
      ),
    );
  }

  Future<void> writeCredential(
    Json data,
    String credential, {
    Future<void> Function()? beforePersist,
  }) async {
    if (secretKey == null) throw StateError('No extension secret key');
    final id = data['id'] as String;
    final file = extensionFile(id, 'secret');
    final box = await cipher.encrypt(
      utf8.encode(credential),
      secretKey: secretKey!,
      aad: secretContext(data),
    );
    await beforePersist?.call();
    await persistJson(file, {'value': base64Encode(box.concatenation())});
  }

  Future<void> deleteCredential(String id) async {
    final file = extensionFile(id, 'secret');
    if (await file.exists()) await file.delete();
  }
}
