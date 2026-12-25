import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

typedef RegistrySlot = ({String key, String name});

/// Registry adapter for explicitly approved HKCU values only. Byte zero is
/// the Windows type (1 UTF-8 string, 3 binary, 4 little-endian DWORD). The
/// remaining bytes hold the value. Null means the named value is absent.
abstract interface class SaveRegistry {
  Future<Uint8List?> read(String key, String name);
  Future<void> write(String key, String name, Uint8List? value);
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

final class WindowsSaveRegistry implements SaveRegistry {
  // One process per snapshot read. Keep writes individual so rollback can
  // tell exactly which approved values may have been changed.
  Future<List<Uint8List?>> readAll(Iterable<RegistrySlot> slots) async {
    final rows = await _invoke([
      for (final slot in slots)
        {'key': slot.key, 'name': slot.name, 'write': false},
    ]);
    return [for (final row in rows) row == '-' ? null : base64Decode(row)];
  }

  @override
  Future<Uint8List?> read(String key, String name) async {
    final result = (await readAll([(key: key, name: name)])).single;
    if (result != null) validateRegistryValue(result);
    return result;
  }

  @override
  Future<void> write(String key, String name, Uint8List? value) async {
    if (value != null) validateRegistryValue(value);
    final result = await _invoke([
      {
        'key': key,
        'name': name,
        'write': true,
        'value': value == null ? null : base64Encode(value),
      },
    ]);
    if (result.single != 'ok') throw StateError('Registry write failed');
  }

  Future<List<String>> _invoke(List<Map<String, Object?>> operations) async {
    final executable = p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final child = await Process.start(executable, [
      '-NoLogo',
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      _program,
    ]);
    final output = child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    final errors = child.stderr.drain<void>();
    try {
      child.stdin.writeln(jsonEncode(operations));
      await child.stdin.close();
      final status = await child.exitCode.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          child.kill();
          return -1;
        },
      );
      await errors;
      final result = await output;
      if (status != 0 || result.length != operations.length) {
        throw StateError('Registry operation failed');
      }
      return result;
    } finally {
      child.kill();
    }
  }

  // Keep all dynamic inputs, including the save bytes, off the command line.
  static const _program = r'''
$ErrorActionPreference = 'Stop'
$requests = [Console]::ReadLine() | ConvertFrom-Json
foreach ($r in $requests) {
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($r.key, [bool]$r.write)
  if ($null -eq $k) {
    if ($r.write) {throw 'Game key must exist'}
    [Console]::WriteLine('-')
    continue
  }
  try {
    $present = $k.GetValueNames() -contains $r.name
    if ($present) {
      $kind = [int]$k.GetValueKind($r.name)
      if ($kind -notin 1,3,4) {throw 'Unsupported type'}
    }
    if ($r.write) {
      if ($null -eq $r.value) {
        $k.DeleteValue($r.name, $false)
      } else {
        $raw = [Convert]::FromBase64String($r.value)
        if ($present -and ($kind -ne $raw[0])) {throw 'Type changed'}
        $kind = [int]$raw[0]
        $bytes = [byte[]]::new($raw.Length - 1)
        [Array]::Copy($raw, 1, $bytes, 0, $bytes.Length)
        switch ($kind) {
          1 {$v = [Text.Encoding]::UTF8.GetString($bytes)}
          3 {$v = $bytes}
          4 {$v = [BitConverter]::ToInt32($bytes, 0)}
          default {throw 'Unsupported type'}
        }
        $k.SetValue($r.name, $v, [Microsoft.Win32.RegistryValueKind]$kind)
      }
      [Console]::WriteLine('ok')
    } elseif ($present) {
      $v = $k.GetValue($r.name)
      switch ($kind) {
        1 {$bytes = [Text.Encoding]::UTF8.GetBytes($v)}
        3 {$bytes = $v}
        4 {$bytes = [BitConverter]::GetBytes([int]$v)}
      }
      if ($bytes.Length -gt 65536) {throw 'Too large'}
      [Console]::WriteLine([Convert]::ToBase64String([byte[]](@($kind) + $bytes)))
    } else {
      [Console]::WriteLine('-')
    }
  } finally {
    $k.Dispose()
  }
}
''';
}

bool sameRegistryValue(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return a == b;
  return sha256.convert(a) == sha256.convert(b);
}
