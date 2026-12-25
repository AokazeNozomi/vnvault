import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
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
  final name = win.PCWSTR(path.toNativeUtf16(allocator: arena));
  final result = win.GetFileAttributes(name);
  if (result.value != 0xffffffff) return result.value;
  var error = result.error;
  // An invalid result can arrive with no error code. Only an independent
  // query confirming absence can resolve that ambiguity. A newly visible
  // entry, an access error or another missing code still blocks startup.
  if (error == win.ERROR_SUCCESS) {
    final check = win.GetFileAttributesEx(
      name,
      win.GetFileExInfoStandard,
      arena<win.WIN32_FILE_ATTRIBUTE_DATA>(),
    );
    if (check.value) throw StateError('Cannot verify storage path');
    error = check.error;
  }
  if (error == win.ERROR_FILE_NOT_FOUND || error == win.ERROR_PATH_NOT_FOUND) {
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

  // fusermount can forward the source as a positional argument to mount.
  // Prefix the entire nonce so a leading base64url '-' cannot be an option.
  static String linuxMountSource(List<int> nonce) =>
      'm${base64Url.encode(nonce)}';

  static String? linuxMountIdentity(
    String table,
    String path, {
    String? expectedSource,
  }) {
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
      // The kernel may reuse the mount ID and device immediately on remount.
      // Also pin the opaque source assigned to this invocation of gocryptfs.
      final separator = fields.indexOf('-', 6);
      if (separator < 6 || fields.length < separator + 4) {
        throw StateError('Cannot verify mount');
      }
      final type = fields[separator + 1];
      final source = fields[separator + 2];
      if (expectedSource != null &&
          (fields[3] != '/' ||
              type != 'fuse.gocryptfs' ||
              source != expectedSource)) {
        throw StateError('Unexpected mount');
      }
      identity = jsonEncode([fields[0], fields[2], fields[3], type, source]);
    }
    return identity;
  }

  /// Read the NTFS entry and its redirect through one handle. Never open the
  /// redirect's destination when checking a foreign or replaced mount.
  static ({String directory, String? redirect, bool deviceRoot})
  windowsPointIdentity(Directory point) {
    if (!Platform.isWindows) throw UnsupportedError('Windows only');
    return using((arena) {
      final handle = win.CreateFile(
        win.PCWSTR(point.path.toNativeUtf16(allocator: arena)),
        win.FILE_READ_ATTRIBUTES,
        win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
        null,
        win.OPEN_EXISTING,
        win.FILE_FLAG_BACKUP_SEMANTICS | win.FILE_FLAG_OPEN_REPARSE_POINT,
        null,
      ).value;
      if (handle.address == win.INVALID_HANDLE_VALUE.address ||
          handle.address == 0) {
        throw StateError('Cannot open mount directory');
      }
      try {
        final info = arena<win.BY_HANDLE_FILE_INFORMATION>();
        if (!win.GetFileInformationByHandle(handle, info).value ||
            info.ref.dwFileAttributes & win.FILE_ATTRIBUTE_DIRECTORY == 0 ||
            info.ref.dwVolumeSerialNumber == 0 ||
            (info.ref.nFileIndexHigh == 0 && info.ref.nFileIndexLow == 0)) {
          throw StateError('Cannot identify mount directory');
        }
        final directory =
            '${info.ref.dwVolumeSerialNumber}:'
            '${info.ref.nFileIndexHigh}:${info.ref.nFileIndexLow}';
        if (info.ref.dwFileAttributes & win.FILE_ATTRIBUTE_REPARSE_POINT == 0) {
          return (directory: directory, redirect: null, deviceRoot: false);
        }
        // REPARSE_DATA_BUFFER, IO_REPARSE_TAG_MOUNT_POINT (ntifs.h).
        const capacity = 16 * 1024;
        final data = arena<Uint8>(capacity);
        final count = arena<Uint32>();
        if (!win.DeviceIoControl(
              handle,
              win.FSCTL_GET_REPARSE_POINT,
              null,
              0,
              data,
              capacity,
              count,
              null,
            ).value ||
            count.value < 16 ||
            count.value > capacity) {
          throw StateError('Cannot read mount redirect');
        }
        final bytes = data.asTypedList(count.value);
        final header = ByteData.sublistView(bytes);
        final offset = header.getUint16(8, Endian.little);
        final length = header.getUint16(10, Endian.little);
        if (header.getUint32(0, Endian.little) != 0xa0000003 ||
            header.getUint16(4, Endian.little) + 8 != bytes.length ||
            offset.isOdd ||
            length.isOdd ||
            length == 0 ||
            16 + offset + length > bytes.length) {
          throw StateError('Invalid mount redirect');
        }
        final target = String.fromCharCodes(
          Uint16List.sublistView(bytes, 16 + offset, 16 + offset + length),
        );
        // Dokany's directory mounts point at a device root. A normal
        // directory junction must never become a writable private session.
        final deviceRoot = RegExp(r'^\\\?\?\\[^\\/:\x00]+\\$').hasMatch(target);
        return (
          directory: directory,
          redirect: sha256.convert(bytes).toString(),
          deviceRoot: deviceRoot,
        );
      } finally {
        if (!win.CloseHandle(handle).value) {
          throw StateError('Cannot release mount check');
        }
      }
    });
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
        if (await _occupied(point)) return false;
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

  // Startup and preflight refuse every existing redirect, including types
  // that we cannot identify. Do not follow one to check whether it exists.
  static Future<bool> _occupied(Directory point) async {
    if (Platform.isLinux) return await _identityAt(point) != null;
    final attributes = _windowsAttributes(point.path);
    if (attributes == null) return false;
    return attributes & win.FILE_ATTRIBUTE_DIRECTORY == 0 ||
        attributes & win.FILE_ATTRIBUTE_REPARSE_POINT != 0;
  }

  Future<String?> _identity({
    String? expectedDirectory,
    String? expectedSource,
  }) async {
    if (Platform.isWindows && await _directDirectory(_point.parent) == null) {
      throw StateError('Cannot verify mount directory');
    }
    return _identityAt(
      _point,
      expectedDirectory: expectedDirectory,
      expectedSource: expectedSource,
    );
  }

  static Future<String?> _identityAt(
    Directory point, {
    String? expectedDirectory,
    String? expectedSource,
  }) async {
    if (Platform.isLinux) {
      final table = await File('/proc/self/mountinfo').readAsString();
      if (table.trim().isEmpty) throw StateError('Cannot read mount table');
      return linuxMountIdentity(
        table,
        p.normalize(point.absolute.path),
        expectedSource: expectedSource,
      );
    }
    // Mounted Dokany directory volumes are reparse points. If the OS cannot
    // verify this directory, retain ownership and refuse further use.
    final identity = windowsPointIdentity(point);
    if (identity.redirect == null) return null;
    if (expectedDirectory != null &&
        (identity.directory != expectedDirectory || !identity.deviceRoot)) {
      throw StateError('Mount directory changed');
    }
    return '${identity.directory}:${identity.redirect}';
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
      if (await _occupied(_point)) {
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
      final before = Platform.isWindows ? windowsPointIdentity(_point) : null;
      if (before?.redirect != null) {
        _foreignMount = true;
        throw StateError('Storage directory busy');
      }
      _owned = true;
      if (Platform.isLinux) {
        final random = Random.secure();
        final source = linuxMountSource(
          List.generate(18, (_) => random.nextInt(256)),
        );
        try {
          await _invoke(_tool, [
            '-q',
            '-nosyslog',
            '-fsname=$source',
            _cipher.path,
            _point.path,
          ], passphrase: passphrase);
        } finally {
          // A failed helper can still leave a disconnected FUSE mount.
          // Cleanup must prove ownership even when the command failed.
          _mountIdentity = await _identity(expectedSource: source);
        }
      } else {
        await _invoke(_tool, [
          '--mount',
          _cipher.path,
          '--drive',
          _point.path,
        ], passphrase: passphrase);
        _mountIdentity = await _identity(expectedDirectory: before?.directory);
      }
      if (_mountIdentity == null) {
        // Never write settings into the underlying plaintext directory.
        throw StateError('Could not verify mount');
      }
      return _point;
    } catch (_) {
      await unmount();
      rethrow;
    }
  }

  @override
  Future<void> unmount() async {
    if (_lease == null) return;
    final current = _owned ? await _identity() : null;
    if (_foreignMount && await _occupied(_point) ||
        current != null && _mountIdentity != current) {
      throw StateError('An existing mount needs to be released manually');
    }
    if (_owned && current != null) {
      if (Platform.isLinux) {
        await _invoke('/usr/bin/fusermount3', ['-u', _point.path]);
      } else {
        await _invoke(_tool, ['--unmount', _point.path]);
      }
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
