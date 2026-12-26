import 'dart:convert';
import 'dart:typed_data';

typedef RegistrySlot = ({String key, String name});

/// Registry adapter for explicitly approved HKCU values only. Byte zero is
/// the Windows type (1 UTF-8 string, 3 binary, 4 little-endian DWORD). The
/// remaining bytes hold the value. Null means the named value is absent.
abstract interface class SaveRegistry {
  Future<Uint8List?> read(String key, String name);
  Future<void> write(String key, String name, Uint8List? value);
}

abstract interface class BatchSaveRegistry implements SaveRegistry {
  Future<List<Uint8List?>> readAll(Iterable<RegistrySlot> slots);
}

void validateRegistryValue(Uint8List bytes) {
  if (bytes.isEmpty ||
      bytes.length > 65537 ||
      !const {1, 3, 4}.contains(bytes.first) ||
      (bytes.first == 4 && bytes.length != 5) ||
      (bytes.first == 1 && utf8.decode(bytes.sublist(1)).contains('\x00'))) {
    throw const FormatException('Unsupported registry value');
  }
}

bool sameRegistryValue(Uint8List? a, Uint8List? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
