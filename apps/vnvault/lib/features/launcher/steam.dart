part of 'runtime.dart';

/// Standard-library entry. A game from another store cannot pass arbitrary
/// arguments to Steam. Only the validated numeric ID reaches the client.
final class SteamGame {
  const SteamGame._(this.appId, this.name);
  final int appId;
  final String name;
}

Future<List<Directory>> _steamRoots() async {
  if (Platform.isWindows) {
    final system = Platform.environment['SystemRoot']!;
    final result = await Process.run(p.join(system, 'System32', 'reg.exe'), [
      'query',
      r'HKCU\Software\Valve\Steam',
      '/v',
      'SteamPath',
    ]);
    final path = RegExp(
      r'REG_SZ\s+(.+)$',
      multiLine: true,
    ).firstMatch(result.stdout as String)?.group(1)?.trim();
    return [
      if (path != null && _localPath(path)) Directory(p.normalize(path)),
      Directory(
        p.join(
          Platform.environment['ProgramFiles(x86)'] ??
              Platform.environment['ProgramFiles']!,
          'Steam',
        ),
      ),
    ];
  }
  final home = Platform.environment['HOME']!;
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

Future<List<SteamGame>> _discoverSteam(Iterable<Directory> roots) async {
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
