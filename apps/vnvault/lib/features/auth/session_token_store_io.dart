import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

import '../../core/origins.dart';
import 'session_token_store.dart';

const _cryptProtectUiForbidden = 0x1;
const _sessionChannel = MethodChannel('dev.vnvault/session');
const _secretService = 'org.freedesktop.secrets';
const _secretServicePath = '/org/freedesktop/secrets';
const _defaultCollectionPath = '/org/freedesktop/secrets/aliases/default';
const _secretServiceInterface = 'org.freedesktop.Secret.Service';
const _collectionInterface = 'org.freedesktop.Secret.Collection';
const _itemInterface = 'org.freedesktop.Secret.Item';
const _applicationId = 'dev.vnvault';
const _maxTokenBytes = 4096;

SessionTokenStore createPlatformSessionTokenStore(String? supportPath) =>
    _IoSessionTokenStore(
      supportPath == null ? null : Directory(supportPath),
    );

final class _IoSessionTokenStore implements SessionTokenStore {
  _IoSessionTokenStore(this._support);

  final Directory? _support;

  Directory? get _directory {
    final support = _support;
    if (support == null) return null;
    return Directory(p.join(support.path, 'session-tokens'));
  }

  File? get _lastOriginFile {
    final dir = _directory;
    return dir == null ? null : File(p.join(dir.path, 'last-origin'));
  }

  Future<Directory> _ensureDirectory() async {
    final dir = _directory;
    if (dir == null) {
      throw StateError('Support directory unavailable for session storage');
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isLinux) {
      await Process.run('chmod', ['700', dir.path], runInShell: false);
    }
    return dir;
  }

  File _dpapiFile(Directory dir, String hash) =>
      File(p.join(dir.path, '$hash.bin'));

  File _fallbackTokenFile(Directory dir, String hash) =>
      File(p.join(dir.path, '$hash.tok'));

  Future<void> _atomicWrite(
    File target,
    Uint8List bytes, {
    bool chmod0600 = false,
  }) async {
    final temp = File(
      '${target.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsBytes(bytes, flush: true);
    try {
      if (chmod0600) {
        final result = await Process.run(
          'chmod',
          ['600', temp.path],
          runInShell: false,
        );
        if (result.exitCode != 0) {
          throw StateError('Could not restrict session token permissions');
        }
      }
      await temp.rename(target.path);
    } catch (_) {
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  @override
  Future<String?> read(Uri origin) async {
    final hash = normalizeOriginKey(origin);
    if (Platform.isIOS) {
      final token = await _sessionChannel.invokeMethod<String>('read', hash);
      return (token == null || token.isEmpty) ? null : token;
    }
    final dir = _directory;
    if (dir == null) return null;
    if (Platform.isWindows) {
      final file = _dpapiFile(dir, hash);
      if (!await file.exists()) return null;
      try {
        final encrypted = await file.readAsBytes();
        if (encrypted.isEmpty || encrypted.length > 65536) return null;
        final decrypted = _dpapiUnprotect(encrypted);
        if (decrypted == null || decrypted.isEmpty) return null;
        return utf8.decode(decrypted);
      } on Object {
        return null;
      }
    }
    if (Platform.isLinux) {
      final fromSecretService = await _linuxSecretRead(hash);
      if (fromSecretService != null && fromSecretService.isNotEmpty) {
        return fromSecretService;
      }
      final fallback = _fallbackTokenFile(dir, hash);
      if (!await fallback.exists()) return null;
      try {
        final token = (await fallback.readAsString()).trim();
        return token.isEmpty ? null : token;
      } on Object {
        return null;
      }
    }
    return null;
  }

  @override
  Future<void> write(Uri origin, String token) async {
    final bytes = Uint8List.fromList(utf8.encode(token));
    if (bytes.isEmpty || bytes.length > _maxTokenBytes) {
      throw const FormatException('Invalid session token');
    }
    final hash = normalizeOriginKey(origin);
    if (Platform.isIOS) {
      await _sessionChannel.invokeMethod<void>('write', {
        'account': hash,
        'token': token,
      });
      return;
    }
    final dir = await _ensureDirectory();
    if (Platform.isWindows) {
      final encrypted = _dpapiProtect(bytes);
      await _atomicWrite(_dpapiFile(dir, hash), encrypted);
      return;
    }
    if (Platform.isLinux) {
      final stored = await _linuxSecretWrite(hash, bytes);
      final fallback = _fallbackTokenFile(dir, hash);
      if (stored) {
        if (await fallback.exists()) await fallback.delete();
        return;
      }
      await _atomicWrite(fallback, bytes, chmod0600: true);
    }
  }

  @override
  Future<void> delete(Uri origin) async {
    final hash = normalizeOriginKey(origin);
    if (Platform.isIOS) {
      await _sessionChannel.invokeMethod<void>('delete', hash);
      return;
    }
    final dir = _directory;
    if (dir == null) return;
    if (Platform.isWindows) {
      final file = _dpapiFile(dir, hash);
      if (await file.exists()) await file.delete();
      return;
    }
    if (Platform.isLinux) {
      await _linuxSecretDelete(hash);
      final fallback = _fallbackTokenFile(dir, hash);
      if (await fallback.exists()) await fallback.delete();
    }
  }

  @override
  Future<Uri?> readLastOrigin() async {
    final file = _lastOriginFile;
    if (file == null || !await file.exists()) return null;
    try {
      final text = (await file.readAsString()).trim();
      if (text.isEmpty || text.length > 2048) return null;
      final uri = parseServerOrigin(text);
      return uri;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> writeLastOrigin(Uri origin) async {
    final safe = parseServerOrigin(origin.toString());
    final dir = await _ensureDirectory();
    final target = File(p.join(dir.path, 'last-origin'));
    await _atomicWrite(target, Uint8List.fromList(utf8.encode(safe.toString())));
  }

  @override
  Future<void> clearLastOrigin() async {
    final file = _lastOriginFile;
    if (file != null && await file.exists()) {
      await file.delete();
    }
  }
}

Uint8List _dpapiProtect(Uint8List plain) => using((arena) {
  final inData = arena<Uint8>(plain.length);
  inData.asTypedList(plain.length).setAll(0, plain);
  final inBlob = arena<win.CRYPT_INTEGER_BLOB>()
    ..ref.cbData = plain.length
    ..ref.pbData = inData;
  final outBlob = arena<win.CRYPT_INTEGER_BLOB>();
  final result = win.CryptProtectData(
    inBlob,
    null,
    null,
    null,
    _cryptProtectUiForbidden,
    outBlob,
  );
  if (!result.value || outBlob.ref.pbData == nullptr) {
    throw StateError('DPAPI encryption failed');
  }
  try {
    return Uint8List.fromList(
      outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
    );
  } finally {
    win.LocalFree(win.HLOCAL(outBlob.ref.pbData));
  }
});

Uint8List? _dpapiUnprotect(Uint8List encrypted) => using((arena) {
  final inData = arena<Uint8>(encrypted.length);
  inData.asTypedList(encrypted.length).setAll(0, encrypted);
  final inBlob = arena<win.CRYPT_INTEGER_BLOB>()
    ..ref.cbData = encrypted.length
    ..ref.pbData = inData;
  final outBlob = arena<win.CRYPT_INTEGER_BLOB>();
  final result = win.CryptUnprotectData(
    inBlob,
    null,
    null,
    null,
    _cryptProtectUiForbidden,
    outBlob,
  );
  if (!result.value || outBlob.ref.pbData == nullptr) return null;
  try {
    return Uint8List.fromList(
      outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
    );
  } finally {
    win.LocalFree(win.HLOCAL(outBlob.ref.pbData));
  }
});

DBusDict _stringMap(Map<String, String> entries) => DBusDict(
  DBusSignature('s'),
  DBusSignature('s'),
  {
    for (final entry in entries.entries)
      DBusString(entry.key): DBusString(entry.value),
  },
);

Map<String, String> _sessionAttributes(String hash) => {
  'application': _applicationId,
  'origin_hash': hash,
};

Future<DBusObjectPath?> _openPlainSession(DBusClient client) async {
  final response = await client.callMethod(
    destination: _secretService,
    path: DBusObjectPath(_secretServicePath),
    interface: _secretServiceInterface,
    name: 'OpenSession',
    values: [const DBusString('plain'), const DBusVariant(DBusString(''))],
  );
  if (response.returnValues.length < 2) return null;
  final sessionPath = response.returnValues[1];
  return sessionPath is DBusObjectPath ? sessionPath : null;
}

Future<List<DBusObjectPath>> _searchItems(
  DBusClient client,
  String hash,
) async {
  final response = await client.callMethod(
    destination: _secretService,
    path: DBusObjectPath(_secretServicePath),
    interface: _secretServiceInterface,
    name: 'SearchItems',
    values: [_stringMap(_sessionAttributes(hash))],
  );
  if (response.returnValues.isEmpty) return const [];
  final unlocked = response.returnValues[0];
  if (unlocked is! DBusArray) return const [];
  return unlocked.children.whereType<DBusObjectPath>().toList();
}

Future<String?> _linuxSecretRead(String hash) async {
  DBusClient? client;
  try {
    client = DBusClient.session();
    final sessionPath = await _openPlainSession(client);
    if (sessionPath == null) return null;
    final items = await _searchItems(client, hash);
    if (items.isEmpty) return null;
    final response = await client.callMethod(
      destination: _secretService,
      path: items.first,
      interface: _itemInterface,
      name: 'GetSecret',
      values: [sessionPath],
    );
    if (response.returnValues.isEmpty) return null;
    final secret = response.returnValues.first;
    if (secret is! DBusStruct || secret.children.length < 3) return null;
    final value = secret.children.elementAt(2);
    if (value is! DBusArray) return null;
    final bytes = value.children.whereType<DBusByte>().map((b) => b.value).toList();
    if (bytes.isEmpty) return null;
    return utf8.decode(bytes);
  } on Object {
    return null;
  } finally {
    await client?.close();
  }
}

Future<bool> _linuxSecretWrite(String hash, Uint8List tokenBytes) async {
  DBusClient? client;
  try {
    client = DBusClient.session();
    final sessionPath = await _openPlainSession(client);
    if (sessionPath == null) return false;
    final properties = DBusDict.stringVariant({
      'org.freedesktop.Secret.Item.Label': const DBusString('VNVault session'),
      'org.freedesktop.Secret.Item.Attributes': _stringMap(
        _sessionAttributes(hash),
      ),
    });
    final secret = DBusStruct([
      sessionPath,
      DBusArray.byte(const []),
      DBusArray.byte(tokenBytes),
      const DBusString('text/plain; charset=utf8'),
    ]);
    final response = await client.callMethod(
      destination: _secretService,
      path: DBusObjectPath(_defaultCollectionPath),
      interface: _collectionInterface,
      name: 'CreateItem',
      values: [properties, secret, const DBusBoolean(true)],
    );
    if (response.returnValues.isEmpty) return false;
    final itemPath = response.returnValues.first;
    final promptPath = response.returnValues.length > 1
        ? response.returnValues[1]
        : null;
    if (promptPath is DBusObjectPath && promptPath.value != '/') {
      return false;
    }
    return itemPath is DBusObjectPath && itemPath.value != '/';
  } on Object {
    return false;
  } finally {
    await client?.close();
  }
}

Future<void> _linuxSecretDelete(String hash) async {
  DBusClient? client;
  try {
    client = DBusClient.session();
    final items = await _searchItems(client, hash);
    for (final item in items) {
      await client.callMethod(
        destination: _secretService,
        path: item,
        interface: _itemInterface,
        name: 'Delete',
      );
    }
  } on Object {
    // Secret Service unavailable or locked; fallback file is deleted separately.
  } finally {
    await client?.close();
  }
}
