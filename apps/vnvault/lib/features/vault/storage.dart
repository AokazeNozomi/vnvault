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

/// gocryptfs on Linux. Windows support requires explicit opt-in with a
/// trusted cppcryptfsctl binary and a running cppcryptfs desktop process.
final class DesktopVaultStorage implements VaultStorage {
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
  RandomAccessFile? _lease;
  bool _owned = false;
  bool _reportedMounted = false;

  @override
  Future<bool> configured() async {
    if (!available) return false;
    return File(p.join(_cipher.path, 'gocryptfs.conf')).exists();
  }

  static bool mountedLinux(String table, String path) {
    final escaped = path
        .replaceAll('\\', r'\134')
        .replaceAll(' ', r'\040')
        .replaceAll('\t', r'\011')
        .replaceAll('\n', r'\012');
    return const LineSplitter().convert(table).any((row) {
      final fields = row.split(' ');
      return fields.length >= 6 && fields[4] == escaped;
    });
  }

  Future<bool> _mounted() async {
    if (Platform.isLinux) {
      final table = await File('/proc/self/mountinfo').readAsString();
      return mountedLinux(table, await _point.resolveSymbolicLinks());
    }
    // Mounted Dokany directory volumes are reparse points. If the OS cannot
    // verify this directory, retain ownership and refuse further use.
    return using((arena) {
      final flags = win.GetFileAttributes(
        win.PCWSTR(_point.path.toNativeUtf16(allocator: arena)),
      ).value;
      if (flags == 0xffffffff) {
        throw StateError('Cannot verify directory mount');
      }
      return flags & 0x400 != 0;
    });
  }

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

  Future<void> _prepare(Directory directory) async {
    if (!p.isAbsolute(directory.path)) {
      throw StateError('Invalid storage directory');
    }
    if (await FileSystemEntity.type(directory.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      if (p.equals(directory.parent.path, directory.path)) {
        throw StateError('Storage volume missing');
      }
      await _prepare(directory.parent);
      await directory.create();
    }
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        !p.equals(
          await directory.resolveSymbolicLinks(),
          p.normalize(directory.absolute.path),
        )) {
      throw StateError('Storage directory must be a direct path');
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
    await _prepare(_point.parent);
    final lease = await File(p.join(_point.parent.path, '.session'))
        .open(mode: FileMode.append);
    try {
      await lease.lock();
    } catch (_) {
      await lease.close();
      rethrow;
    }
    _lease = lease;
    try {
      await _prepare(_cipher);
      await _prepare(_point);
      if (await _mounted() ||
          !await _point.list().isEmpty ||
          p.isWithin(_point.path, _cipher.path) ||
          p.isWithin(_cipher.path, _point.path) ||
          p.equals(_point.path, _cipher.path)) {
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
      _reportedMounted = true;
      if (!await _mounted()) {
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
    if (_owned && (_reportedMounted || await _mounted())) {
      if (Platform.isLinux) {
        await _invoke('/usr/bin/fusermount3', ['-u', _point.path]);
      } else {
        await _invoke(_tool, ['--unmount', _point.path]);
      }
      _reportedMounted = false;
      if (await _mounted()) throw StateError('Storage remains mounted');
    }
    _owned = false;
    await _lease!.close();
    _lease = null;
  }
}
