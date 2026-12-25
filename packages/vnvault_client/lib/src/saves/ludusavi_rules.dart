import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../save_paths.dart';
import '../storage_paths.dart';
import 'windows_registry.dart';

const maxSaveFiles = 4096;

String saveRuleKey(String path) =>
    sha256.convert(utf8.encode(path)).toString().substring(0, 24);

bool isValidSaveSegment(String name) =>
    name.isNotEmpty &&
    name.length <= 200 &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !name.startsWith('.') &&
    !RegExp(r'[\x00-\x1f<>:"/\\|?*]').hasMatch(name) &&
    !RegExp(
      r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])($|\.)',
      caseSensitive: false,
    ).hasMatch(name);

void validateSaveSegment(String name) {
  if (!isValidSaveSegment(name)) {
    throw const FormatException('Unsafe save path');
  }
}

Map<String, String> windowsSaveRoots(
  String? prefix,
  String wineUser,
  String? windowsProfile,
) {
  validateSaveSegment(wineUser);
  if (windowsProfile != null &&
      (prefix != null || !p.isAbsolute(windowsProfile))) {
    throw ArgumentError('Expected one absolute Windows profile');
  }
  final native = prefix == null && windowsProfile == null;
  if (native && !Platform.isWindows) return {};
  final home =
      windowsProfile ??
      (prefix == null
          ? Platform.environment['USERPROFILE']
          : p.join(p.absolute(prefix), 'drive_c', 'users', wineUser));
  if (home == null) return {};
  return {
    'winAppData':
        (native ? Platform.environment['APPDATA'] : null) ??
        p.join(home, 'AppData', 'Roaming'),
    'winLocalAppData':
        (native ? Platform.environment['LOCALAPPDATA'] : null) ??
        p.join(home, 'AppData', 'Local'),
    'winLocalAppDataLow': p.join(home, 'AppData', 'LocalLow'),
    'winDocuments': p.join(home, 'Documents'),
  };
}

/// Resolve explicit directory entries tagged save from a trusted Ludusavi
/// manifest. Wildcards, arbitrary home paths, files and registry entries are
/// outside this directory-only subset. Review the result before enabling it.
Map<String, String> ludusaviSaveDirectories(
  String manifest,
  String title,
  String gameDirectory, {
  String? prefix,
  String? windowsProfile,
  String wineUser = 'steamuser',
}) {
  final entries = loadYaml(manifest);
  if (entries is! YamlMap) {
    throw const FormatException('Invalid Ludusavi manifest');
  }
  final game = entries[title];
  if (game is! YamlMap || game['files'] is! YamlMap) return {};
  final locations = <String, String>{
    'base': p.absolute(gameDirectory),
    ...windowsSaveRoots(prefix, wineUser, windowsProfile),
  };
  final result = <String, String>{};
  for (final row in (game['files'] as YamlMap).entries) {
    final key = row.key;
    final options = row.value;
    if (key is! String ||
        options is! YamlMap ||
        options['tags'] is! YamlList ||
        !(options['tags'] as YamlList).contains('save')) {
      continue;
    }
    final parts = key.split('/');
    final anchor = parts.first;
    if (parts.length < 2 || !anchor.startsWith('<') || !anchor.endsWith('>')) {
      continue;
    }
    final root = locations[anchor.substring(1, anchor.length - 1)];
    if (root == null ||
        parts.skip(1).any((s) => !isValidSaveSegment(s)) ||
        p.extension(parts.last).isNotEmpty) {
      continue;
    }
    if (options['when'] case final YamlList rules) {
      final os = prefix != null || windowsProfile != null || Platform.isWindows
          ? 'windows'
          : 'linux';
      if (!rules.any(
        (r) =>
            r is YamlMap &&
            r['store'] == null &&
            (r['os'] == null || r['os'] == os),
      )) {
        continue;
      }
    }
    result['manifest-${saveRuleKey(key)}'] = p.joinAll([
      root,
      ...parts.skip(1),
    ]);
  }
  return result;
}

/// Restricted rules for one installation. When supplied, these replace the
/// broad automatic save-directory guesses. Explicit extra directories remain.
final class LudusaviRules {
  LudusaviRules._(
    this._game,
    this._windowsProfile,
    this._files,
    this._registry,
    this._store,
    this.filePatterns,
  );
  final String _game;
  final String? _windowsProfile;
  final Map<String, SaveFileRule> _files;
  final Map<String, RegistrySlot> _registry;
  final SaveRegistry? _store;

  /// The exact supported entries from the manifest, for approval before sync.
  final List<String> filePatterns;
  int get fileRuleCount => _files.length;
  int get registryValueCount => _registry.length;
}

String ludusaviRuleGame(LudusaviRules rules) => rules._game;
String? ludusaviRuleWindowsProfile(LudusaviRules rules) =>
    rules._windowsProfile;
Map<String, SaveFileRule> ludusaviRuleFiles(LudusaviRules rules) =>
    rules._files;
Map<String, RegistrySlot> ludusaviRuleRegistry(LudusaviRules rules) =>
    rules._registry;
SaveRegistry? ludusaviRuleStore(LudusaviRules rules) => rules._store;

class SaveFileRule {
  SaveFileRule(this.path, {this.pattern, this.exact, this.depth = 31});
  final String path;
  final Glob? pattern;
  final String? exact;
  final int depth;

  bool matches(String relative) => pattern?.matches(relative) ?? true;

  Stream<FileSystemEntity> list(StoragePaths paths) async* {
    final start = exact == null ? path : p.join(path, exact);
    await paths.check(start);
    final type = await FileSystemEntity.type(start, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.file && exact != null) {
      yield File(start);
      return;
    }
    if (type != FileSystemEntityType.directory) {
      throw const FormatException('Invalid save directory');
    }
    final queue = [(Directory(start), 1)];
    var count = 0;
    while (queue.isNotEmpty) {
      final (directory, level) = queue.removeLast();
      await paths.check(directory.path);
      await for (final item in directory.list(followLinks: false)) {
        if (++count > 20000) {
          throw const FormatException('Save scan limit exceeded');
        }
        if (item is Directory) {
          if (level < depth) {
            queue.add((item, level + 1));
          } else if (level == 31) {
            throw const FormatException('Excessive save nesting');
          }
          continue;
        }
        if (item is File && isSaveStagingFile(p.basename(item.path))) continue;
        final relative = p.split(p.relative(item.path, from: path)).join('/');
        if (matches(relative)) yield item;
      }
    }
  }
}

/// The active receipt uses forward-slash paths relative to the executable.
/// Compare case-insensitively on every platform since saves can move across
/// filesystems. A missing asset and its directory must stay reserved too.
class PackagedFiles {
  PackagedFiles(String game, Set<String> paths)
    : _game = p.normalize(p.absolute(game)) {
    for (final path in paths) {
      final name = path.toLowerCase();
      _files.add(name);
      for (var i = name.indexOf('/'); i >= 0; i = name.indexOf('/', i + 1)) {
        _directories.add(name.substring(0, i));
      }
    }
  }

  final String _game;
  final _files = <String>{};
  final _directories = <String>{};

  bool conflicts(String target) {
    if (_files.isEmpty || !p.isWithin(_game, target)) return false;
    final name = p
        .split(p.relative(target, from: _game))
        .join('/')
        .toLowerCase();
    if (_files.contains(name) || _directories.contains(name)) return true;
    for (var i = name.indexOf('/'); i >= 0; i = name.indexOf('/', i + 1)) {
      if (_files.contains(name.substring(0, i))) return true;
    }
    return false;
  }
}

class SaveLocations {
  SaveLocations(
    this.files,
    this.registry,
    this.store,
    this.marker,
    this.packaged,
    this.paths,
  );
  final Map<String, SaveFileRule> files;
  final Map<String, RegistrySlot> registry;
  final SaveRegistry? store;
  final String marker;
  final PackagedFiles packaged;
  final StoragePaths paths;

  Future<Map<String, File>> listFiles() async {
    final selected = <String, File>{};
    final seen = <String>{};
    for (final root in files.entries) {
      await for (final file in root.value.list(paths)) {
        if (file is! File) {
          throw const FormatException('Linked or invalid save file');
        }
        if (packaged.conflicts(file.path) || !seen.add(file.path)) continue;
        final relative = p
            .split(p.relative(file.path, from: root.value.path))
            .join('/');
        selected['${root.key}/$relative'] = file;
        if (selected.length > maxSaveFiles) {
          throw const FormatException('Too many save files');
        }
      }
    }
    return selected;
  }
}

bool _applicable(dynamic options, String os) {
  if (options is! YamlMap ||
      options['tags'] is! YamlList ||
      !(options['tags'] as YamlList).contains('save')) {
    return false;
  }
  final conditions = options['when'];
  return conditions == null ||
      (conditions is YamlList &&
          conditions.any(
            (r) =>
                r is YamlMap &&
                r.keys.every((key) => key == 'os') &&
                (r['os'] == null || r['os'] == os),
          ));
}

/// Parse a trusted manifest for one exact title. Files must be under the
/// installation or a named Windows profile directory. Registry access also
/// requires a local allowlist of exact keys and named values.
LudusaviRules ludusaviRules(
  String manifest,
  String title,
  String gameDirectory, {
  String? prefix,
  String? windowsProfile,
  String wineUser = 'steamuser',
  Map<String, List<String>> registryValues = const {},
  SaveRegistry? registryStore,
  bool allowWindowsProfile = true,
}) {
  final gamePath = p.normalize(p.absolute(gameDirectory));
  final entries = loadYaml(manifest);
  if (entries is! YamlMap || entries[title] is! YamlMap) {
    throw const FormatException('Manifest title missing');
  }
  final game = entries[title] as YamlMap;
  final os = prefix != null || windowsProfile != null || Platform.isWindows
      ? 'windows'
      : 'linux';
  final anchors = {
    'base': gamePath,
    ...windowsSaveRoots(prefix, wineUser, windowsProfile),
  };
  final files = <String, SaveFileRule>{};
  final patterns = <String>[];
  if (game['files'] case final YamlMap rows) {
    if (rows.length > 128) throw const FormatException('Too many file rules');
    for (final row in rows.entries) {
      final key = row.key;
      if (key is! String || key.length > 512 || !_applicable(row.value, os)) {
        continue;
      }
      final parts = key.split('/');
      final anchor = parts.removeAt(0);
      if (parts.isEmpty ||
          parts.length > 20 ||
          !anchor.startsWith('<') ||
          !anchor.endsWith('>')) {
        continue;
      }
      final base = anchors[anchor.substring(1, anchor.length - 1)];
      if (base == null ||
          parts.any(
            (part) =>
                !isValidSaveSegment(part.replaceAll(RegExp(r'[*?]'), 'x')) ||
                part.contains(RegExp(r'[{}\[\]]')),
          )) {
        continue;
      }
      final first = parts.indexWhere((s) => s.contains(RegExp(r'[*?]')));
      // Never scan an entire AppData or Documents tree.
      if (anchor != '<base>' && first == 0) continue;
      if (anchor != '<base>' &&
          !allowWindowsProfile &&
          windowsProfile == null) {
        throw const FormatException('Profile saves are disabled');
      }
      if (first < 0) {
        final leaf = parts.removeLast();
        files['manifest-${saveRuleKey(key)}'] = SaveFileRule(
          p.joinAll([base, ...parts]),
          pattern: Glob(
            Glob.quote(leaf),
            context: p.posix,
            recursive: p.extension(leaf).isEmpty,
            caseSensitive: true,
          ),
          exact: leaf,
        );
      } else {
        final pattern = parts.skip(first).join('/');
        if (pattern == '**' && first == 0 ||
            RegExp(r'[*?]').allMatches(pattern).length > 12) {
          continue;
        }
        files['manifest-${saveRuleKey(key)}'] = SaveFileRule(
          p.joinAll([base, ...parts.take(first)]),
          pattern: Glob(pattern, context: p.posix, caseSensitive: true),
          depth: pattern.contains('**') ? 31 : parts.length - first,
        );
      }
      patterns.add(key);
    }
  }
  final values = <String, RegistrySlot>{};
  for (final row in registryValues.entries) {
    final key = row.key;
    final parts = key.split('/');
    final records = game['registry'];
    if (!allowWindowsProfile ||
        windowsProfile != null ||
        prefix != null ||
        (registryStore == null && !Platform.isWindows)) {
      throw UnsupportedError('Registry saves require native Windows');
    }
    if (records is! YamlMap ||
        !_applicable(records[key], 'windows') ||
        parts.length < 3 ||
        parts.length > 4 ||
        parts[0] != 'HKEY_CURRENT_USER' ||
        parts[1] != 'Software' ||
        parts.last.toLowerCase() != title.toLowerCase() ||
        parts
            .skip(2)
            .any(
              (s) =>
                  !isValidSaveSegment(s) ||
                  !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9 ._()-]{0,99}$')
                      .hasMatch(s) ||
                  const {
                    'microsoft',
                    'windows',
                    'classes',
                    'policies',
                    'wow6432node',
                    'clients',
                    'registeredapplications',
                    'environment',
                    'run',
                    'runonce',
                    'startup',
                    'appdatalow',
                    'odbc',
                  }.contains(s.toLowerCase()),
            )) {
      throw const FormatException('Unapproved game registry key');
    }
    for (final name in row.value) {
      if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9 _-]{0,63}$').hasMatch(name)) {
        throw const FormatException('Invalid registry value name');
      }
      final label = 'registry-${saveRuleKey('$key/$name'.toLowerCase())}/value';
      if (values.containsKey(label) || values.length >= 16) {
        throw const FormatException('Invalid registry value list');
      }
      values[label] = (key: parts.skip(1).join(r'\'), name: name);
    }
  }
  if (files.isEmpty && values.isEmpty) {
    throw const FormatException('No compatible save rules');
  }
  return LudusaviRules._(
    gamePath,
    windowsProfile,
    files,
    values,
    values.isEmpty ? null : registryStore ?? WindowsSaveRegistry(),
    List.unmodifiable(patterns),
  );
}
