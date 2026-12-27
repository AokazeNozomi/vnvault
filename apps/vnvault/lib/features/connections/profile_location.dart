import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Online selections always come from the authenticated server. The pointer
/// is only for offline access, when the user cannot present an API key.
class ProfileLocation {
  ProfileLocation(
    this.root,
    Uri server,
    String account, {
    required this.private,
    this.verifyStorage,
    this.verifyCleanup,
  }) : _legacy = _hash('$server\n$account');

  final Directory root;
  final String _legacy;
  final bool private;
  final Future<void> Function()? verifyStorage;
  final Future<void> Function()? verifyCleanup;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static final _digest = RegExp(r'^[0-9a-f]{64}$');

  // Avoid writing a server-wide owner identifier to disk.
  String _selector(String owner) => _hash('$_legacy\n$private\n$owner');

  File get _pointer => File(p.join(root.path, '$_legacy.owner'));

  Future<FileSystemEntityType> _pointerType() async {
    final type = await FileSystemEntity.type(_pointer.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw StateError('Unsafe offline profile');
    }
    return type;
  }

  Future<Directory> resolve(String? owner, {required bool inMemory}) async {
    if (owner != null && !_digest.hasMatch(owner)) {
      throw StateError('Invalid profile identity');
    }
    String? selector = owner == null ? null : _selector(owner);
    if (selector == null &&
        !inMemory &&
        await _pointerType() == FileSystemEntityType.file) {
      if (await _pointer.length() != 64) {
        throw StateError('Invalid offline profile');
      }
      selector = await _pointer.readAsString();
      if (!_digest.hasMatch(selector)) {
        throw StateError('Invalid offline profile');
      }
    }
    // Old, unbound profiles remain offline only. Never upload an unowned
    // installation or save merely because a user knows the local label.
    final namespace = selector == null
        ? _legacy
        : _hash('vnvault-profile-v1\n$_legacy\n$private\n$selector');
    final directory = Directory(p.join(root.path, namespace));
    if (inMemory) return directory;
    // Offline selection may have awaited several reads since the mount check.
    await verifyStorage?.call();
    await directory.create(recursive: !private);
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw StateError('Unsafe profile directory');
    }
    for (final name in [
      private ? 'vault_library.sqlite' : 'library.sqlite',
      'work.sqlite',
    ]) {
      for (final suffix in ['', '-journal', '-shm', '-wal']) {
        final type = await FileSystemEntity.type(
          p.join(directory.path, '$name$suffix'),
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.file) {
          throw StateError('Unsafe profile file');
        }
      }
    }
    return directory;
  }

  /// Publish only after the database is ready and this login still owns its
  /// attempt. Never write through an existing file or follow a redirect.
  Future<void> remember(String owner, void Function() checkActive) async {
    if (!_digest.hasMatch(owner)) throw StateError('Invalid profile identity');
    await _pointerType();
    final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
    await verifyStorage?.call();
    checkActive();
    final next = await File('${_pointer.path}.$suffix.tmp')
        .create(exclusive: true);
    try {
      await verifyStorage?.call();
      checkActive();
      await next.writeAsString(_selector(owner), flush: true);
      await verifyStorage?.call();
      checkActive();
      await next.rename(_pointer.path);
    } catch (_) {
      await (verifyCleanup ?? verifyStorage)?.call();
      await next.delete();
      rethrow;
    }
  }
}
