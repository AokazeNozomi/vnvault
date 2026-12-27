import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

typedef WindowsPointIdentity = ({
  String directory,
  String? redirect,
  bool deviceRoot,
});

/// Returns Win32 file attributes, or null when the entry does not exist.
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

/// Offloads [_windowsAttributes] so stalled volumes do not block the UI isolate.
Future<int?> windowsAttributesAsync(String path) =>
    Isolate.run(() => _windowsAttributes(path));

/// Verifies [path] is not a directory or reparse point when present.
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

/// Offloads [_checkWindowsFile] so stalled volumes do not block the UI isolate.
Future<void> checkWindowsFileAsync(String path) =>
    Isolate.run(() => _checkWindowsFile(path));

/// Expands 8.3 names without using the physical path as the expected path.
/// A separate component walk rejects redirected ancestors, even when a later
/// component is missing or a redirect happens to lead back to the same tree.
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

/// Offloads [_windowsDirectory] so stalled volumes do not block the UI isolate.
Future<String?> windowsDirectoryAsync(String path) =>
    Isolate.run(() => _windowsDirectory(path));

/// Read the NTFS entry and its redirect through one handle. Never open the
/// redirect's destination when checking a foreign or replaced mount.
WindowsPointIdentity windowsPointIdentity(Directory point) =>
    _windowsPointIdentityAt(point.path);

/// Offloads [windowsPointIdentity] so stalled volumes do not block the UI isolate.
Future<WindowsPointIdentity> windowsPointIdentityAsync(Directory point) {
  final path = point.path;
  return Isolate.run(() => _windowsPointIdentityAt(path));
}

WindowsPointIdentity _windowsPointIdentityAt(String path) {
  if (!Platform.isWindows) throw UnsupportedError('Windows only');
  return using((arena) {
    final handle = win.CreateFile(
      win.PCWSTR(path.toNativeUtf16(allocator: arena)),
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
