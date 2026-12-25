import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

/// Platform boundary. A mount stays owned until unmount verifies release.
abstract interface class VaultStorage {
  Future<bool> configured();
  Future<Directory> mount(String passphrase, {required bool initialize});
  Future<void> unmount();
}

abstract interface class VaultStorageMonitor implements VaultStorage {
  Future<bool> attached();
}

int? _windowsAttributes(String path) => using((arena) {
  final result = win.GetFileAttributes(
    win.PCWSTR(path.toNativeUtf16(allocator: arena)),
  );
  if (result.value != 0xffffffff) return result.value;
  if (result.error == win.ERROR_FILE_NOT_FOUND ||
      result.error == win.ERROR_PATH_NOT_FOUND) {
    return null;
  }
  throw StateError('Cannot verify storage path');
});

void _checkWindowsFile(String path) {
  final attributes = _windowsAttributes(path);
  if (attributes != null &&
      attributes &
              (win.FILE_ATTRIBUTE_DIRECTORY |
                  win.FILE_ATTRIBUTE_REPARSE_POINT) !=
          0) {
    throw StateError('Invalid storage file');
  }
}

// Expand 8.3 names without using the physical path as the expected path.
// A separate component walk rejects redirected ancestors, even when a later
// component is missing or a redirect happens to lead back to the same tree.
String? _windowsDirectory(String path) {
  final parts = p.split(path);
  var current = parts.first;
  for (final part in parts.skip(1)) {
    current = p.join(current, part);
    final attributes = _windowsAttributes(current);
    if (attributes == null) return null;
    if (attributes & win.FILE_ATTRIBUTE_DIRECTORY == 0 ||
        attributes & win.FILE_ATTRIBUTE_REPARSE_POINT != 0) {
      throw StateError('Storage directory must be a direct path');
    }
  }
  return using((arena) {
    final input = win.PCWSTR(path.toNativeUtf16(allocator: arena));
    final size = win.GetLongPathName(input, null, 0).value;
    if (size == 0) throw StateError('Cannot verify storage path');
    final output = win.wsalloc(size, arena);
    final length = win.GetLongPathName(input, output, size).value;
    if (length == 0 || length >= size) {
      throw StateError('Cannot verify storage path');
    }
    return output.toDartString(length: length);
  });
}

Future<Directory?> _directDirectory(Directory directory) async {
  final path = directory.path;
  if (!p.isAbsolute(path) ||
      path.contains('\x00') ||
      p.split(path).contains('..')) {
    throw StateError('Invalid storage directory');
  }
  final normalized = p.normalize(path);
  final String expected;
  if (Platform.isWindows) {
    final expanded = _windowsDirectory(normalized);
    if (expanded == null) return null;
    expected = expanded;
  } else {
    final kind = await FileSystemEntity.type(path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return null;
    if (kind != FileSystemEntityType.directory) {
      throw StateError('Invalid storage directory');
    }
    expected = normalized;
  }
  if (!p.equals(await directory.resolveSymbolicLinks(), expected)) {
    throw StateError('Storage directory must be a direct path');
  }
  return Directory(expected);
}

/// The mount owner holds an exclusive byte until release is verified.
/// The startup check only tries a shared read lock on an existing file.
/// Opening a second handle here could drop the owner's POSIX process lock.
final class _SessionLease {
  _SessionLease._(this.path, this.file);
  final String path;
  final RandomAccessFile file;
  static final _held = <String>{};

  static Future<_SessionLease?> open(
    Directory parent, {
    required bool probe,
  }) async {
    final path = p.join(parent.path, '.session');
    final key = p.canonicalize(path);
    if (!_held.add(key)) throw StateError('Session in use');
    RandomAccessFile? handle;
    try {
      if (Platform.isWindows) _checkWindowsFile(path);
      final kind = await FileSystemEntity.type(path, followLinks: false);
      if (kind != FileSystemEntityType.file &&
          kind != FileSystemEntityType.notFound) {
        throw StateError('Invalid session file');
      }
      try {
        handle = await File(path)
            .open(mode: probe ? FileMode.read : FileMode.append);
      } on PathNotFoundException {
        if (!probe) rethrow;
        _held.remove(key);
        return null;
      }
      await handle.lock(probe ? FileLock.shared : FileLock.exclusive, 0, 1);
      return _SessionLease._(key, handle);
    } catch (_) {
      try {
        await handle?.close();
      } finally {
        _held.remove(key);
      }
      rethrow;
    }
  }

  Future<void> close() async {
    await file.close();
    _held.remove(path);
  }
}

/// gocryptfs on Linux. Windows support requires explicit opt-in with a
/// trusted cppcryptfsctl binary and a running cppcryptfs desktop process.
final class DesktopVaultStorage implements VaultStorageMonitor {
  static bool get available {
    if (Platform.isLinux) {
      return Platform.environment['XDG_RUNTIME_DIR'] != null &&
          File('/usr/bin/gocryptfs').existsSync() &&
          File('/usr/bin/fusermount3').existsSync();
    }
    if (Platform.isWindows) {
      final path = Platform.environment['VNV_CRYPT_CTL'];
      return path != null && p.isAbsolute(path) && File(path).existsSync();
    }
    return false;
  }

  String get _home => Platform.isWindows
      ? Platform.environment['LOCALAPPDATA']!
      : Platform.environment['XDG_DATA_HOME'] ??
            p.join(Platform.environment['HOME']!, '.local', 'share');
  Directory get _cipher => Directory(
    Platform.environment['VNV_STORAGE_ROOT'] ??
        p.join(_home, 'vnvault', 'data'),
  );
  Directory get _point => Directory(
    p.join(
      Platform.isLinux ? Platform.environment['XDG_RUNTIME_DIR']! : _home,
      'vnvault',
      'run',
    ),
  );
  String get _tool => Platform.isLinux
      ? '/usr/bin/gocryptfs'
      : Platform.environment['VNV_CRYPT_CTL']!;
  _SessionLease? _lease;
  bool _owned = false;
  bool _unverifiedMount = false;
  bool _foreignMount = false;
  String? _mountIdentity;

  @override
  Future<bool> configured() async {
    if (!available) return false;
    final config = File(p.join(_cipher.path, 'gocryptfs.conf'));
    if (Platform.isWindows) {
      if (await _directDirectory(_cipher) == null) return false;
      _checkWindowsFile(config.path);
    }
    return config.exists();
  }

  static bool mountedLinux(String table, String path) =>
      linuxMountIdentity(table, path) != null;

  static String? linuxMountIdentity(String table, String path) {
    final escaped = path
        .replaceAll('\\', r'\134')
        .replaceAll(' ', r'\040')
        .replaceAll('\t', r'\011')
        .replaceAll('\n', r'\012');
    String? identity;
    for (final row in const LineSplitter().convert(table)) {
      final fields = row.split(' ');
      if (fields.length < 6 || fields[4] != escaped) continue;
      if (identity != null) throw StateError('Ambiguous mount');
      identity = '${fields[0]}:${fields[2]}';
    }
    return identity;
  }

  /// Check only the known runtime path, even if mount tools are no longer
  /// installed. Never inspect a cipher directory or adopt an existing mount.
  static Future<bool> startupReady({Directory? runtime}) async {
    if (!Platform.isWindows && !Platform.isLinux) return true;
    final base =
        runtime?.path ??
        Platform.environment[Platform.isLinux
            ? 'XDG_RUNTIME_DIR'
            : 'LOCALAPPDATA'];
    // This launcher cannot create a Linux mount without a runtime directory.
    if (base == null) return Platform.isLinux;
    if (!p.isAbsolute(base)) return false;
    try {
      final requested = Directory(p.join(base, 'vnvault'));
      final parent = await _directDirectory(requested) ?? requested;
      final point = Directory(p.join(parent.path, 'run'));
      final lease = await _SessionLease.open(parent, probe: true);
      try {
        if (await _identityAt(point, allowMissing: true) != null) return false;
        if (Platform.isWindows) return true;
        final type = await FileSystemEntity.type(
          point.path,
          followLinks: false,
        );
        return type == FileSystemEntityType.notFound ||
            type == FileSystemEntityType.directory;
      } finally {
        await lease?.close();
      }
    } on Object {
      // Busy, inaccessible and ambiguous states all need the same neutral UI.
      return false;
    }
  }

  Future<String?> _identity() async {
    if (Platform.isWindows && await _directDirectory(_point.parent) == null) {
      throw StateError('Cannot verify mount directory');
    }
    return _identityAt(_point);
  }

  static Future<String?> _identityAt(
    Directory point, {
    bool allowMissing = false,
  }) async {
    if (Platform.isLinux) {
      final table = await File('/proc/self/mountinfo').readAsString();
      if (table.trim().isEmpty) throw StateError('Cannot read mount table');
      return linuxMountIdentity(table, p.normalize(point.absolute.path));
    }
    // Mounted Dokany directory volumes are reparse points. If the OS cannot
    // verify this directory, retain ownership and refuse further use.
    final attributes = _windowsAttributes(point.path);
    if (attributes == null && allowMissing) return null;
    if (attributes == null || attributes & win.FILE_ATTRIBUTE_DIRECTORY == 0) {
      throw StateError('Invalid mount point');
    }
    return attributes & win.FILE_ATTRIBUTE_REPARSE_POINT != 0
        ? 'reparse'
        : null;
  }

  @override
  Future<bool> attached() async =>
      _owned &&
      _mountIdentity != null &&
      await _identity() == _mountIdentity &&
      await configured();

  Future<void> _invoke(
    String program,
    List<String> args, {
    String? passphrase,
  }) async {
    final process = await Process.start(program, args, runInShell: false);
    // Neither diagnostics nor the initialization output (which can include
    // recovery material) may reach logs or the launcher console.
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    try {
      if (passphrase != null) process.stdin.writeln(passphrase);
      await process.stdin.close();
      final code = await process.exitCode.timeout(const Duration(seconds: 30));
      if (code != 0) throw StateError('Storage operation failed');
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      rethrow;
    }
  }

  static Future<Directory> _prepare(Directory directory) async {
    final existing = await _directDirectory(directory);
    if (existing != null) return existing;
    if (p.equals(directory.parent.path, directory.path)) {
      throw StateError('Storage volume missing');
    }
    await _prepare(directory.parent);
    await directory.create();
    return await _directDirectory(directory) ??
        (throw StateError('Cannot verify storage directory'));
  }

  /// Both directories must be separate even when Windows spells one through
  /// a short alias and the other through its long path.
  static Future<void> prepareDirectories(
    Directory cipher,
    Directory point,
  ) async {
    final data = await _prepare(cipher);
    final mount = await _prepare(point);
    if (p.isWithin(mount.path, data.path) ||
        p.isWithin(data.path, mount.path) ||
        p.equals(mount.path, data.path)) {
      throw StateError('Storage directory busy');
    }
  }

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    if (!available || _lease != null) throw StateError('Storage unavailable');
    if (passphrase.isEmpty ||
        passphrase.contains(RegExp(r'[\r\n\x00]')) ||
        utf8.encode(passphrase).length > 128 ||
        (Platform.isWindows && passphrase.contains(RegExp(r'[^\x20-\x7e]')))) {
      throw const FormatException('Invalid passphrase');
    }
    final parent = await _prepare(_point.parent);
    _lease = await _SessionLease.open(parent, probe: false);
    if (_lease == null) throw StateError('Storage unavailable');
    try {
      if ((Platform.isLinux || await _point.exists()) &&
          await _identity() != null) {
        // A crashed launcher may have left a live mount. Never adopt or
        // unmount a volume we did not create. Hold the lease for a retry.
        _foreignMount = true;
        throw StateError('Storage directory busy');
      }
      await prepareDirectories(_cipher, _point);
      if (await _identity() != null) {
        _foreignMount = true;
        throw StateError('Storage directory busy');
      }
      if (!await _point.list().isEmpty) {
        throw StateError('Storage directory busy');
      }
      if (initialize) {
        if (!await _cipher.list().isEmpty) {
          throw StateError('Storage already initialized');
        }
        await _invoke(
          _tool,
          Platform.isLinux
              ? ['-init', '-q', _cipher.path]
              : ['--init', _cipher.path],
          passphrase: passphrase,
        );
      } else if (!await configured()) {
        throw StateError('Storage unconfigured');
      }
      _owned = true;
      await _invoke(
        _tool,
        Platform.isLinux
            ? ['-q', '-nosyslog', _cipher.path, _point.path]
            : ['--mount', _cipher.path, '--drive', _point.path],
        passphrase: passphrase,
      );
      _unverifiedMount = true;
      _mountIdentity = await _identity();
      if (_mountIdentity == null) {
        // Never write settings into the underlying plaintext directory.
        throw StateError('Could not verify mount');
      }
      _unverifiedMount = false;
      return _point;
    } catch (_) {
      await unmount();
      rethrow;
    }
  }

  @override
  Future<void> unmount() async {
    if (_lease == null) return;
    final current = _foreignMount || _owned ? await _identity() : null;
    if (current != null &&
        (_foreignMount ||
            (_mountIdentity != null && _mountIdentity != current))) {
      throw StateError('An existing mount needs to be released manually');
    }
    if (_owned && (_unverifiedMount || current != null)) {
      if (Platform.isLinux) {
        await _invoke('/usr/bin/fusermount3', ['-u', _point.path]);
      } else {
        await _invoke(_tool, ['--unmount', _point.path]);
      }
      _unverifiedMount = false;
      if (await _identity() != null) {
        throw StateError('Storage remains mounted');
      }
    }
    _owned = false;
    _mountIdentity = null;
    _foreignMount = false;
    await _lease!.close();
    _lease = null;
  }
}
