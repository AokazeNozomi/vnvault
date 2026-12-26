import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

import 'save_registry.dart';

export 'save_registry.dart';

const _maxBinaryBytes = 65536;
const _maxStringUtf16Bytes = _maxBinaryBytes * 2 + 2;

final class WindowsSaveRegistry implements BatchSaveRegistry {
  static const _readAccess = win.KEY_QUERY_VALUE;
  static final _writeAccess = win.REG_SAM_FLAGS(
    win.KEY_QUERY_VALUE | win.KEY_SET_VALUE,
  );

  void _requireWindows() {
    if (!Platform.isWindows) {
      throw UnsupportedError('Registry saves require native Windows');
    }
  }

  /// Reads multiple slots, opening each distinct HKCU subkey only once.
  @override
  Future<List<Uint8List?>> readAll(Iterable<RegistrySlot> slots) async {
    _requireWindows();
    final opened = <String, win.HKEY?>{};
    try {
      final results = <Uint8List?>[];
      for (final slot in slots) {
        final hKey = opened.containsKey(slot.key)
            ? opened[slot.key]
            : (opened[slot.key] = _openKey(slot.key, write: false));
        results.add(hKey == null ? null : _queryValue(hKey, slot.name));
      }
      return results;
    } finally {
      for (final hKey in opened.values) {
        if (hKey != null) win.RegCloseKey(hKey);
      }
    }
  }

  @override
  Future<Uint8List?> read(String key, String name) async {
    final result = (await readAll([(key: key, name: name)])).single;
    if (result != null) validateRegistryValue(result);
    return result;
  }

  @override
  Future<void> write(String key, String name, Uint8List? value) async {
    _requireWindows();
    if (value != null) validateRegistryValue(value);
    final hKey = _openKey(key, write: true);
    if (hKey == null) throw StateError('Game key must exist');
    try {
      using((arena) {
        final namePtr = arena.pcwstr(name);
        if (value == null) {
          final status = win.RegDeleteValue(hKey, namePtr);
          if (status != win.ERROR_SUCCESS &&
              status != win.ERROR_FILE_NOT_FOUND) {
            throw StateError('Registry write failed');
          }
          return;
        }
        final lpType = arena<Uint32>();
        final lpcbData = arena<Uint32>();
        final probe = win.RegQueryValueEx(
          hKey,
          namePtr,
          lpType,
          nullptr,
          lpcbData,
        );
        if (probe == win.ERROR_SUCCESS || probe == win.ERROR_MORE_DATA) {
          if (lpType.value != value.first) {
            throw const FormatException('Registry type mismatch');
          }
        } else if (probe != win.ERROR_FILE_NOT_FOUND) {
          throw StateError('Registry write failed');
        }
        final win.WIN32_ERROR status;
        switch (value.first) {
          case 1:
            final text = utf8.decode(value.sublist(1));
            final ptr = arena.pcwstr(text);
            status = win.RegSetValueEx(
              hKey,
              namePtr,
              win.REG_SZ,
              ptr.cast<Uint8>(),
              (text.length + 1) * 2,
            );
          case 3:
            final length = value.length - 1;
            if (length == 0) {
              status = win.RegSetValueEx(
                hKey,
                namePtr,
                win.REG_BINARY,
                nullptr,
                0,
              );
            } else {
              final ptr = arena<Uint8>(length);
              ptr.asTypedList(length).setRange(0, length, value, 1);
              status = win.RegSetValueEx(
                hKey,
                namePtr,
                win.REG_BINARY,
                ptr,
                length,
              );
            }
          case 4:
            final ptr = arena<Uint8>(4);
            ptr.asTypedList(4).setRange(0, 4, value, 1);
            status = win.RegSetValueEx(hKey, namePtr, win.REG_DWORD, ptr, 4);
          default:
            throw const FormatException('Unsupported registry value');
        }
        if (status != win.ERROR_SUCCESS) {
          throw StateError('Registry write failed');
        }
      });
    } finally {
      win.RegCloseKey(hKey);
    }
  }

  win.HKEY? _openKey(String key, {required bool write}) => using((arena) {
    final keyPtr = arena.pcwstr(key);
    final phk = arena<Pointer>();
    final status = win.RegOpenKeyEx(
      win.HKEY_CURRENT_USER,
      keyPtr,
      0,
      write ? _writeAccess : _readAccess,
      phk,
    );
    if (status == win.ERROR_FILE_NOT_FOUND) return null;
    if (status != win.ERROR_SUCCESS) {
      throw StateError(
        write ? 'Registry write failed' : 'Registry read failed',
      );
    }
    return win.HKEY(phk.value);
  });

  Uint8List? _queryValue(win.HKEY hKey, String name) => using((arena) {
    final namePtr = arena.pcwstr(name);
    final lpType = arena<Uint32>();
    final lpcbData = arena<Uint32>();
    final probe = win.RegQueryValueEx(hKey, namePtr, lpType, nullptr, lpcbData);
    if (probe == win.ERROR_FILE_NOT_FOUND) return null;
    if (probe != win.ERROR_SUCCESS) {
      throw StateError('Registry read failed');
    }
    final kind = lpType.value;
    final int maxRaw;
    if (kind == win.REG_SZ) {
      maxRaw = _maxStringUtf16Bytes;
    } else if (kind == win.REG_BINARY) {
      maxRaw = _maxBinaryBytes;
    } else if (kind == win.REG_DWORD) {
      maxRaw = 4;
    } else {
      throw const FormatException('Unsupported registry value');
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      final size = lpcbData.value;
      if (size > maxRaw) {
        throw const FormatException('Unsupported registry value');
      }
      final buffer = arena<Uint8>(size == 0 ? 1 : size);
      final status = win.RegQueryValueEx(
        hKey,
        namePtr,
        lpType,
        buffer,
        lpcbData,
      );
      if (status == win.ERROR_FILE_NOT_FOUND) return null;
      if (status == win.ERROR_MORE_DATA) {
        if (lpType.value != kind) {
          throw const FormatException('Unsupported registry value');
        }
        continue;
      }
      if (status != win.ERROR_SUCCESS) {
        throw StateError('Registry read failed');
      }
      if (lpType.value != kind) {
        throw const FormatException('Unsupported registry value');
      }
      return _decodeValue(kind, buffer, lpcbData.value);
    }
    throw StateError('Registry value changed during read');
  });

  Uint8List _decodeValue(int kind, Pointer<Uint8> buffer, int byteLength) {
    switch (kind) {
      case 1:
        if (byteLength % 2 != 0) {
          throw const FormatException('Unsupported registry value');
        }
        final codeUnitCount = byteLength ~/ 2;
        final units = codeUnitCount == 0
            ? Uint16List(0)
            : Uint16List.fromList(
                buffer.cast<Uint16>().asTypedList(codeUnitCount),
              );
        final end = units.isNotEmpty && units.last == 0
            ? units.length - 1
            : units.length;
        final text = String.fromCharCodes(units, 0, end);
        final encoded = utf8.encode(text);
        if (encoded.length > _maxBinaryBytes) {
          throw const FormatException('Unsupported registry value');
        }
        final out = Uint8List(1 + encoded.length)..[0] = 1;
        out.setRange(1, out.length, encoded);
        validateRegistryValue(out);
        return out;
      case 3:
        if (byteLength > _maxBinaryBytes) {
          throw const FormatException('Unsupported registry value');
        }
        final out = Uint8List(1 + byteLength)..[0] = 3;
        if (byteLength > 0) {
          out.setRange(1, out.length, buffer.asTypedList(byteLength));
        }
        return out;
      case 4:
        if (byteLength != 4) {
          throw const FormatException('Unsupported registry value');
        }
        final out = Uint8List(5)..[0] = 4;
        out.setRange(1, 5, buffer.asTypedList(4));
        return out;
      default:
        throw const FormatException('Unsupported registry value');
    }
  }
}
