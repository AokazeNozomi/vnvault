import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win;

/// Standard-library entry. A game from another store cannot pass arbitrary
/// arguments to Steam. Only the validated numeric ID reaches the client.
final class SteamGame {
  const SteamGame._(this.appId, this.name);
  final int appId;
  final String name;
}

String? _readWindowsSteamPath() => using((arena) {
  final subKey = win.PCWSTR(
    r'Software\Valve\Steam'.toNativeUtf16(allocator: arena),
  );
  final valueName = win.PCWSTR('SteamPath'.toNativeUtf16(allocator: arena));
  final size = arena<Uint32>();
  final probe = win.RegGetValue(
    win.HKEY_CURRENT_USER,
    subKey,
    valueName,
    win.RRF_RT_REG_SZ,
    null,
    null,
    size,
  );
  if (probe != win.ERROR_SUCCESS ||
      size.value < 2 ||
      size.value.isOdd ||
      size.value > 65536) {
    return null;
  }
  final buffer = arena<Uint8>(size.value);
  final read = win.RegGetValue(
    win.HKEY_CURRENT_USER,
    subKey,
    valueName,
    win.RRF_RT_REG_SZ,
    null,
    buffer,
    size,
  );
  if (read != win.ERROR_SUCCESS || size.value < 2 || size.value.isOdd) {
    return null;
  }
  final units = Uint16List.sublistView(buffer.asTypedList(size.value));
  var length = units.length;
  while (length > 0 && units[length - 1] == 0) {
    length--;
  }
  if (length == 0) return null;
  return String.fromCharCodes(units, 0, length).trim();
});

Future<List<Directory>> steamRoots() async {
  if (Platform.isWindows) {
    final path = _readWindowsSteamPath();
    final programFiles =
        Platform.environment['ProgramFiles(x86)'] ??
        Platform.environment['ProgramFiles'];
    return [
      if (path != null && _localPath(path)) Directory(p.normalize(path)),
      if (programFiles != null && programFiles.isNotEmpty)
        Directory(p.join(programFiles, 'Steam')),
    ];
  }
  final home = Platform.environment['HOME'];
  if (home == null || home.isEmpty) return const [];
  return [
    Directory(p.join(home, '.local', 'share', 'Steam')),
    Directory(p.join(home, '.steam', 'steam')),
  ];
}

bool _localPath(String value) =>
    !value.contains(RegExp(r'[\x00-\x1f]')) &&
    (Platform.isWindows
        ? RegExp(r'^[A-Za-z]:[/\\]').hasMatch(value)
        : value.startsWith('/'));

/// Only inspect one-line string pairs in the two local Steam file formats.
/// Ignore nested structures, unrelated metadata and malformed entries.
Future<List<(String, String)>> _steamFields(File file) async {
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > 1024 * 1024) {
      return const [];
    }
    final pairs = RegExp(
      r'^\s*"([^"\r\n]+)"[ \t]+"((?:\\.|[^"\\\r\n])*)"\s*$',
      multiLine: true,
    );
    return [
      for (final match in pairs.allMatches(await file.readAsString()))
        (
          match.group(1)!.toLowerCase(),
          match.group(2)!.replaceAll(r'\\', '\\').replaceAll(r'\"', '"'),
        ),
    ];
  } on FileSystemException {
    return const [];
  } on FormatException {
    return const [];
  }
}

Future<List<SteamGame>> discoverSteamGames(Iterable<Directory> roots) async {
  final paths = <String>{};
  for (final root in roots) {
    try {
      final location = await root.resolveSymbolicLinks();
      if (!paths.add(location)) continue;
      for (final (key, value) in await _steamFields(
        File(p.join(location, 'steamapps', 'libraryfolders.vdf')),
      )) {
        if ((key == 'path' || int.tryParse(key) != null) && _localPath(value)) {
          paths.add(p.normalize(value));
        }
      }
    } on FileSystemException {
      continue;
    }
  }
  final games = <int, SteamGame>{};
  final manifest = RegExp(r'^appmanifest_([1-9][0-9]{0,9})\.acf$');
  for (final root in paths) {
    try {
      final apps = Directory(p.join(root, 'steamapps'));
      await for (final file in apps.list(followLinks: false)) {
        if (file is! File) continue;
        final number = manifest.firstMatch(p.basename(file.path))?.group(1);
        if (number == null) continue;
        final id = int.parse(number);
        if (id > 0xffffffff || games.containsKey(id)) continue;
        final fields = Map.fromEntries(
          (await _steamFields(file)).map((e) => MapEntry(e.$1, e.$2)),
        );
        final flags = int.tryParse(fields['stateflags'] ?? '') ?? 0;
        final name = fields['name']?.trim();
        if (fields['appid'] == number &&
            (flags & 4) != 0 &&
            name != null &&
            name.isNotEmpty &&
            name.length <= 512) {
          games[id] = SteamGame._(id, name);
        }
      }
    } on FileSystemException {
      // A removable library can disappear during discovery.
      continue;
    }
  }
  return games.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
