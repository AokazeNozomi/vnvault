import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'vnvault_client.dart';

const _maxBytes = 32 * 1024 * 1024;
const _chunk = 8192;
const _maxFiles = 4096;
final _hash = RegExp(r'^[0-9a-f]{64}$');

final class SaveSnapshot {
  SaveSnapshot._(Map<String, dynamic> value)
    : id = value['id'] as String,
      parent = value['parent'] as String?,
      createdAt = DateTime.parse(value['createdAt'] as String),
      files = value['files'] as int,
      bytes = value['bytes'] as int,
      digest = value['digest'] as String,
      current = value['current'] as bool,
      conflict = value['conflict'] as bool {
    if (!_hash.hasMatch(id) ||
        !_hash.hasMatch(digest) ||
        files < 1 ||
        files > _maxFiles ||
        bytes < 1 ||
        bytes > _maxBytes) {
      throw const FormatException('Invalid save metadata');
    }
  }
  final String id;
  final String? parent;
  final DateTime createdAt;
  final int files;
  final int bytes;
  final String digest;
  final bool current;
  final bool conflict;
}

final class SaveConflict implements Exception {
  const SaveConflict({this.preserved});
  final SaveSnapshot? preserved;
  @override
  String toString() =>
      'Save files differ. Choose a snapshot to restore or explicitly keep local progress.';
}

typedef SaveRequest = Future<String> Function(int id, String request);
typedef _Version = ({String id, String digest});

/// Create once per game session. Keep stateDirectory on the same side of the
/// privacy boundary as the game. Use a distinct profile for each account.
final class SaveSync {
  SaveSync(
    Client client,
    int id,
    String gameDirectory, {
    String? prefix,
    String? title,
    String wineUser = 'steamuser',
    String? stateDirectory,
    String? profile,
    List<String> extraDirectories = const [],
    Map<String, String> locations = const {},
    LudusaviRules? rules,
  }) : this.withRequest(
         (game, body) => client.save.sync(game, body),
         id,
         gameDirectory,
         stateDirectory: stateDirectory,
         profile: '${client.host}|${profile ?? "default"}',
         extraDirectories: extraDirectories,
         locations: locations,
         rules: rules,
         prefix: prefix,
         title: title,
         wineUser: wineUser,
       );

  SaveSync.withRequest(
    this._send,
    this.id,
    String gameDirectory, {
    String? prefix,
    String? title,
    String wineUser = 'steamuser',
    String? stateDirectory,
    String profile = 'default',
    List<String> extraDirectories = const [],
    Map<String, String> locations = const {},
    LudusaviRules? rules,
  }) : _game = p.normalize(p.absolute(gameDirectory)),
       _rules = rules,
       _state = File(
         p.join(
           p.absolute(stateDirectory ?? p.join(gameDirectory, '.vnvault-sync')),
           '${sha256.convert(utf8.encode(jsonEncode([profile, id])))}.json',
         ),
       ),
       _extra = Map.of(locations) {
    if (id < 1) throw ArgumentError('Invalid game ID');
    for (final directory in extraDirectories) {
      final parts = p.split(directory);
      if (parts.isEmpty || p.isAbsolute(directory)) {
        throw ArgumentError('Expected a game-relative directory');
      }
      for (final part in parts) {
        _segment(part);
      }
      _extra['extra-${_key(directory.replaceAll(r'\', '/'))}'] = p.join(
        _game,
        directory,
      );
    }
    if (rules != null && !p.equals(_game, rules._game)) {
      throw ArgumentError('Ludusavi rules belong to another installation');
    }
    if (rules == null &&
        title != null &&
        _validSegment(title) &&
        (prefix != null || Platform.isWindows)) {
      final roots = _windows(prefix, wineUser);
      for (final entry in roots.entries) {
        _extra.putIfAbsent(
          'win-${entry.key}',
          () => p.join(entry.value, title),
        );
      }
    }
  }

  final SaveRequest _send;
  final int id;
  final File _state;
  final String _game;
  final Map<String, String> _extra;
  final LudusaviRules? _rules;
  _Version? _launched;
  bool _started = false;

  Future<Map<String, dynamic>> _request(Map<String, Object?> input) async {
    final result =
        jsonDecode(await _send(id, jsonEncode(input))) as Map<String, dynamic>;
    if (result.containsKey('error')) throw StateError('Save request rejected');
    return result;
  }

  Future<List<SaveSnapshot>> history() async {
    final value = await _request({'op': 'history'});
    final data = (value['history'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    return data.map(SaveSnapshot._).toList();
  }

  Future<SaveSnapshot?> _current() async =>
      (await history()).where((s) => s.current).firstOrNull;

  Future<_Version?> _base() async {
    await _noLinks(_state.path);
    if (!await _state.exists()) return null;
    if (await _state.length() > 512) {
      throw const FormatException('Invalid local save marker');
    }
    final marker =
        jsonDecode(await _state.readAsString()) as Map<String, dynamic>;
    final version = (
      id: marker['id'] as String,
      digest: marker['digest'] as String,
    );
    if (!_hash.hasMatch(version.id) || !_hash.hasMatch(version.digest)) {
      throw const FormatException('Invalid local save marker');
    }
    return version;
  }

  Future<SaveSnapshot> _mark(SaveSnapshot snapshot) async {
    if (snapshot.conflict || !snapshot.current) {
      throw SaveConflict(preserved: snapshot);
    }
    await _noLinks(_state.path);
    await _state.parent.create(recursive: true);
    final temp = File('${_state.path}.${_nonce()}.part');
    await temp.create(exclusive: true);
    try {
      await temp.writeAsString(
        jsonEncode({'id': snapshot.id, 'digest': snapshot.digest}),
        flush: true,
      );
      await temp.rename(_state.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
    return snapshot;
  }

  Future<SaveSnapshot> _upload(_Archive archive, String? parent) async {
    final start = await _request({
      'op': 'begin',
      'bytes': archive.data.length,
      'digest': archive.digest,
      'files': archive.items.length,
      'parent': parent,
    });
    final revision = start['id'] as String;
    if (!_hash.hasMatch(revision)) {
      throw const FormatException('Invalid save revision');
    }
    for (var at = 0; at < archive.data.length; at += _chunk) {
      final bytes = Uint8List.sublistView(
        archive.data,
        at,
        min(archive.data.length, at + _chunk),
      );
      await _request({
        'op': 'write',
        'id': revision,
        'part': at ~/ _chunk,
        'payload': base64Encode(bytes),
      });
    }
    final record = SaveSnapshot._(
      await _request({'op': 'commit', 'id': revision}),
    );
    if (record.digest != archive.digest || record.id != revision) {
      throw const FormatException('Save upload failed');
    }
    return record;
  }

  Future<_Archive> _download(SaveSnapshot snapshot) async {
    final bytes = BytesBuilder(copy: false);
    for (var at = 0; at < snapshot.bytes; at += _chunk) {
      final response = await _request({
        'op': 'read',
        'id': snapshot.id,
        'part': at ~/ _chunk,
      });
      final chunk = base64Decode(response['payload'] as String);
      if (chunk.length != min(_chunk, snapshot.bytes - at)) {
        throw const FormatException('Invalid save block');
      }
      bytes.add(chunk);
    }
    final data = bytes.takeBytes();
    if (sha256.convert(data).toString() != snapshot.digest) {
      throw const FormatException('Save integrity check failed');
    }
    return _Archive.unpack(data, snapshot.files);
  }

  Future<SaveSnapshot?> beforeLaunch() async {
    if (_started) throw StateError('A game session is already open');
    final base = await _base();
    final snapshots = await history();
    final remote = snapshots.where((s) => s.current).firstOrNull;
    final roots = await _locations();
    final local = await _Archive.read(roots);
    SaveSnapshot? selected;
    if (remote == null) {
      if (local != null) selected = await _mark(await _upload(local, null));
    } else if (local?.digest == remote.digest) {
      selected = await _mark(remote);
    } else if (local == null || local.digest == base?.digest) {
      final incoming = await _download(remote);
      await _replace(roots, local, incoming);
      selected = await _mark(remote);
    } else {
      // Retrying the same unresolved conflict must not consume more quota.
      if (base?.id != remote.id) {
        final branch = snapshots
            .where((s) => s.conflict && s.digest == local.digest)
            .firstOrNull;
        if (branch != null) throw SaveConflict(preserved: branch);
      }
      selected = await _mark(await _upload(local, base?.id));
    }
    _launched = selected == null
        ? null
        : (id: selected.id, digest: selected.digest);
    _started = true;
    return selected;
  }

  /// Keep the starting revision even if another process updates the marker.
  Future<SaveSnapshot?> afterExit() async {
    if (!_started) {
      throw StateError('Call beforeLaunch before recording a save');
    }
    _started = false;
    final local = await _Archive.read(await _locations());
    if (local == null || local.digest == _launched?.digest) return null;
    return _mark(await _upload(local, _launched?.id));
  }

  Future<SaveSnapshot> keepLocal() async {
    if (_started) throw StateError('Close the game before resolving a save');
    final remote = await _current();
    final local = await _Archive.read(await _locations());
    if (local == null) throw StateError('No local saves');
    if (remote != null && local.digest == remote.digest) return _mark(remote);
    return _mark(await _upload(local, remote?.id));
  }

  /// Promote a prior snapshot as a new version. Preserve divergent local
  /// data as a separate branch before replacing any files on disk.
  Future<SaveSnapshot> restore(String revision) async {
    if (_started) throw StateError('Close the game before restoring a save');
    final all = await history();
    final head = all.singleWhere((s) => s.current);
    final source = all.singleWhere((s) => s.id == revision);
    final roots = await _locations();
    final incoming = await _download(source);
    incoming.validate(roots);
    final local = await _Archive.read(roots);
    if (local != null && !all.any((s) => s.digest == local.digest)) {
      await _upload(local, null);
    }
    final selected = source.current ? head : await _upload(incoming, head.id);
    if (!selected.current) throw SaveConflict(preserved: selected);
    await _replace(roots, local, incoming);
    return _mark(selected);
  }

  Future<_Locations> _locations() async {
    await _noLinks(_game);
    final game = Directory(_game);
    if (!await game.exists()) throw StateError('Game directory unavailable');
    final roots = <String, String>{};
    final children = _rules == null
        ? await game.list(followLinks: false).toList()
        : <FileSystemEntity>[];
    for (final root in ['Saves', 'Save', 'savedata']) {
      if (_rules != null) break;
      final matches = children
          .where((e) => p.basename(e.path).toLowerCase() == root.toLowerCase())
          .toList();
      if (matches.length > 1) {
        throw const FormatException('Ambiguous save directories');
      }
      roots[root.toLowerCase()] = matches.isEmpty
          ? p.join(_game, root)
          : matches.single.path;
    }
    for (final entry in _extra.entries) {
      _segment(entry.key);
      if (!p.isAbsolute(entry.value)) {
        throw ArgumentError('Expected an absolute save location');
      }
      final root = p.normalize(entry.value);
      if (roots.containsKey(entry.key)) {
        throw ArgumentError('Duplicate save label');
      }
      if (!roots.values.any((other) => p.equals(other, root))) {
        roots[entry.key] = root;
      }
    }
    for (final root in roots.values) {
      if (p.dirname(root) == root ||
          p.equals(root, _game) ||
          p.isWithin(root, _game) ||
          p.isWithin(root, _state.path) ||
          roots.values.any((other) => p.isWithin(root, other))) {
        throw ArgumentError('Overlapping save locations');
      }
      await _noLinks(root);
    }
    final files = <String, _FileRule>{
      for (final root in roots.entries) root.key: _FileRule(root.value),
    };
    final rules = _rules;
    if (rules != null) {
      for (final rule in rules._files.entries) {
        if (files.containsKey(rule.key)) {
          throw ArgumentError('Duplicate save label');
        }
        await _noLinks(rule.value.path);
        files[rule.key] = rule.value;
      }
    }
    return _Locations(
      files,
      rules?._registry ?? const {},
      rules?._store,
      _state.path,
    );
  }
}

String _nonce() {
  final random = Random.secure();
  return base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
}

String _key(String path) =>
    sha256.convert(utf8.encode(path)).toString().substring(0, 24);

bool _validSegment(String name) =>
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

void _segment(String name) {
  if (!_validSegment(name)) throw const FormatException('Unsafe save path');
}

Future<void> _noLinks(String path) async {
  var here = path;
  while (true) {
    if (await FileSystemEntity.type(here, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const FormatException('Linked save path');
    }
    final next = p.dirname(here);
    if (next == here) return;
    here = next;
  }
}

Map<String, String> _windows(String? prefix, String wineUser) {
  _segment(wineUser);
  if (prefix == null && !Platform.isWindows) return {};
  final home = prefix == null
      ? Platform.environment['USERPROFILE']
      : p.join(p.absolute(prefix), 'drive_c', 'users', wineUser);
  if (home == null) return {};
  return {
    'winAppData':
        (prefix == null ? Platform.environment['APPDATA'] : null) ??
        p.join(home, 'AppData', 'Roaming'),
    'winLocalAppData':
        (prefix == null ? Platform.environment['LOCALAPPDATA'] : null) ??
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
    ..._windows(prefix, wineUser),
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
        parts.skip(1).any((s) => !_validSegment(s)) ||
        p.extension(parts.last).isNotEmpty) {
      continue;
    }
    if (options['when'] case final YamlList rules) {
      final os = prefix != null || Platform.isWindows ? 'windows' : 'linux';
      if (!rules.any(
        (r) =>
            r is YamlMap &&
            r['store'] == null &&
            (r['os'] == null || r['os'] == os),
      )) {
        continue;
      }
    }
    result['manifest-${_key(key)}'] = p.joinAll([root, ...parts.skip(1)]);
  }
  return result;
}

/// Restricted rules for one installation. When supplied, these replace the
/// broad automatic save-directory guesses. Explicit extra directories remain.
final class LudusaviRules {
  LudusaviRules._(this._game, this._files, this._registry, this._store);
  final String _game;
  final Map<String, _FileRule> _files;
  final Map<String, _Slot> _registry;
  final SaveRegistry? _store;
  int get fileRuleCount => _files.length;
  int get registryValueCount => _registry.length;
}

typedef _Slot = ({String key, String name});

/// Registry adapter for explicitly approved HKCU values only. Byte zero is
/// the Windows type (1 UTF-8 string, 3 binary, 4 little-endian DWORD). The
/// remaining bytes hold the value. Null means the named value is absent.
abstract interface class SaveRegistry {
  Future<Uint8List?> read(String key, String name);
  Future<void> write(String key, String name, Uint8List? value);
}

class _FileRule {
  _FileRule(this.path, {this.pattern, this.exact, this.depth = 31});
  final String path;
  final Glob? pattern;
  final String? exact;
  final int depth;

  bool matches(String relative) => pattern?.matches(relative) ?? true;

  Stream<FileSystemEntity> list() async* {
    final start = exact == null ? path : p.join(path, exact);
    await _noLinks(start);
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
      await _noLinks(directory.path);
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
        final relative = p.split(p.relative(item.path, from: path)).join('/');
        if (matches(relative)) yield item;
      }
    }
  }
}

class _Locations {
  _Locations(this.files, this.registry, this.store, this.marker);
  final Map<String, _FileRule> files;
  final Map<String, _Slot> registry;
  final SaveRegistry? store;
  final String marker;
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
  String wineUser = 'steamuser',
  Map<String, List<String>> registryValues = const {},
  SaveRegistry? registryStore,
}) {
  final gamePath = p.normalize(p.absolute(gameDirectory));
  final entries = loadYaml(manifest);
  if (entries is! YamlMap || entries[title] is! YamlMap) {
    throw const FormatException('Manifest title missing');
  }
  final game = entries[title] as YamlMap;
  final os = prefix != null || Platform.isWindows ? 'windows' : 'linux';
  final anchors = {'base': gamePath, ..._windows(prefix, wineUser)};
  final files = <String, _FileRule>{};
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
                !_validSegment(part.replaceAll(RegExp(r'[*?]'), 'x')) ||
                part.contains(RegExp(r'[{}\[\]]')),
          )) {
        continue;
      }
      final first = parts.indexWhere((s) => s.contains(RegExp(r'[*?]')));
      // Never scan an entire AppData or Documents tree.
      if (anchor != '<base>' && first == 0) continue;
      if (first < 0) {
        final leaf = parts.removeLast();
        files['manifest-${_key(key)}'] = _FileRule(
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
        files['manifest-${_key(key)}'] = _FileRule(
          p.joinAll([base, ...parts.take(first)]),
          pattern: Glob(pattern, context: p.posix, caseSensitive: true),
          depth: pattern.contains('**') ? 31 : parts.length - first,
        );
      }
    }
  }
  final values = <String, _Slot>{};
  for (final row in registryValues.entries) {
    final key = row.key;
    final parts = key.split('/');
    final records = game['registry'];
    if (prefix != null || (registryStore == null && !Platform.isWindows)) {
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
                  !_validSegment(s) ||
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
      final label = 'registry-${_key('$key/$name'.toLowerCase())}/value';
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
    files,
    values,
    values.isEmpty ? null : registryStore ?? _WindowsRegistry(),
  );
}

void _validateRegistry(Uint8List bytes) {
  if (bytes.isEmpty ||
      bytes.length > 65537 ||
      !const {1, 3, 4}.contains(bytes.first) ||
      (bytes.first == 4 && bytes.length != 5) ||
      (bytes.first == 1 && utf8.decode(bytes.sublist(1)).contains('\x00'))) {
    throw const FormatException('Unsupported registry value');
  }
}

final class _WindowsRegistry implements SaveRegistry {
  @override
  Future<Uint8List?> read(String key, String name) async {
    final encoded = await _invoke(key, name, false, null);
    if (encoded == '-') return null;
    final result = base64Decode(encoded);
    _validateRegistry(result);
    return result;
  }

  @override
  Future<void> write(String key, String name, Uint8List? value) async {
    if (value != null) _validateRegistry(value);
    await _invoke(key, name, true, value);
  }

  Future<String> _invoke(
    String key,
    String name,
    bool write,
    Uint8List? value,
  ) async {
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
    final output = child.stdout.transform(utf8.decoder).join();
    final errors = child.stderr.drain<void>();
    try {
      child.stdin.writeln(
        jsonEncode({
          'key': key,
          'name': name,
          'write': write,
          'value': value == null ? null : base64Encode(value),
        }),
      );
      await child.stdin.close();
      final status = await child.exitCode.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          child.kill();
          return -1;
        },
      );
      await errors;
      final result = (await output).trim();
      if (status != 0 || result.isEmpty) {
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
$r = [Console]::ReadLine() | ConvertFrom-Json
$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($r.key, [bool]$r.write)
if ($null -eq $k) {
  if ($r.write) {throw 'Game key must exist'}
  [Console]::Write('-')
  exit 0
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
    [Console]::Write('ok')
  } elseif ($present) {
    $v = $k.GetValue($r.name)
    switch ($kind) {
      1 {$bytes = [Text.Encoding]::UTF8.GetBytes($v)}
      3 {$bytes = $v}
      4 {$bytes = [BitConverter]::GetBytes([int]$v)}
    }
    if ($bytes.Length -gt 65536) {throw 'Too large'}
    [Console]::Write([Convert]::ToBase64String([byte[]](@($kind) + $bytes)))
  } else {
    [Console]::Write('-')
  }
} finally {
  $k.Dispose()
}
''';
}

// Each entry is a big-endian pair of uint32 lengths followed by UTF-8 name
// and raw bytes. The encoded directory is a configured label, never an OS path.
class _Archive {
  _Archive(this.data, this.items);
  final Uint8List data;
  final Map<String, Uint8List> items;
  late final digest = sha256.convert(data).toString();

  static _Archive unpack(Uint8List data, int count) {
    final header = ByteData.sublistView(data);
    var at = 0;
    final items = <String, Uint8List>{};
    for (var i = 0; i < count; i++) {
      if (at + 8 > data.length) {
        throw const FormatException('Invalid save header');
      }
      final nameLength = header.getUint32(at);
      final length = header.getUint32(at + 4);
      at += 8;
      if (nameLength > 4096 || at + nameLength + length > data.length) {
        throw const FormatException('Invalid save entry');
      }
      final name = utf8.decode(
        Uint8List.sublistView(data, at, at + nameLength),
      );
      at += nameLength;
      if (items.containsKey(name)) {
        throw const FormatException('Duplicate save name');
      }
      items[name] = Uint8List.sublistView(data, at, at + length);
      at += length;
    }
    if (at != data.length) throw const FormatException('Unexpected save bytes');
    return _Archive(data, items);
  }

  void validate(_Locations roots) {
    final names = <String>{};
    final directories = <String>{};
    final destinations = <String>{};
    for (final name in items.keys) {
      if (roots.registry.containsKey(name)) {
        _validateRegistry(items[name]!);
        continue;
      }
      final parts = name.split('/');
      if (parts.length < 2 ||
          parts.length > 32 ||
          !roots.files.containsKey(parts.first) ||
          !roots.files[parts.first]!.matches(parts.skip(1).join('/'))) {
        throw const FormatException('Unmapped save directory');
      }
      for (final part in parts) {
        _segment(part);
      }
      final lower = name.toLowerCase();
      final target = _target(roots, name);
      if (!destinations.add(target.toLowerCase()) ||
          p.equals(target, roots.marker) ||
          !names.add(lower) ||
          directories.contains(lower) ||
          RegExp(
            r'\.(exe|com|msi|bat|ps1|cmd|dll|lnk|vbs|sh|scr|url|desktop|so)$',
          ).hasMatch(lower)) {
        throw const FormatException('Unsafe save name');
      }
      for (var i = 1; i < parts.length; i++) {
        final directory = parts.take(i).join('/').toLowerCase();
        if (names.contains(directory)) {
          throw const FormatException('Conflicting save paths');
        }
        directories.add(directory);
      }
    }
  }

  static Future<_Archive?> read(_Locations roots) async {
    final files = <String, File>{};
    final seen = <String>{};
    for (final root in roots.files.entries) {
      await for (final file in root.value.list()) {
        if (file is! File) {
          throw const FormatException('Linked or invalid save file');
        }
        if (!seen.add(file.path)) continue;
        final relative = p
            .split(p.relative(file.path, from: root.value.path))
            .join('/');
        files['${root.key}/$relative'] = file;
        if (files.length > _maxFiles) {
          throw const FormatException('Too many save files');
        }
      }
    }
    final registry = <String, Uint8List>{};
    for (final entry in roots.registry.entries) {
      final slot = entry.value;
      final value = await roots.store!.read(slot.key, slot.name);
      if (value != null) {
        _validateRegistry(value);
        registry[entry.key] = value;
      }
    }
    if (files.isEmpty && registry.isEmpty) return null;
    if (files.length + registry.length > _maxFiles) {
      throw const FormatException('Too many save entries');
    }
    final builder = BytesBuilder(copy: false);
    for (final name in [...files.keys, ...registry.keys]..sort()) {
      final file = files[name];
      if (file != null) await _noLinks(file.path);
      final label = utf8.encode(name);
      final length = file == null
          ? registry[name]!.length
          : await file.length();
      if (label.length > 4096 ||
          builder.length + label.length + length + 8 > _maxBytes) {
        throw const FormatException('Save snapshot too large');
      }
      final header = ByteData(8)
        ..setUint32(0, label.length)
        ..setUint32(4, length);
      builder
        ..add(header.buffer.asUint8List())
        ..add(label);
      if (file == null) {
        builder.add(registry[name]!);
        continue;
      }
      final before = builder.length;
      await for (final block in file.openRead(0, length)) {
        builder.add(block);
      }
      if (builder.length - before != length || await file.length() != length) {
        throw const SaveConflict();
      }
    }
    final result = unpack(builder.takeBytes(), files.length + registry.length);
    result.validate(roots);
    return result;
  }
}

String _target(_Locations roots, String name) {
  final parts = name.split('/');
  final root = roots.files[parts.first]!.path;
  final target = p.joinAll([root, ...parts.skip(1)]);
  if (!p.isWithin(root, target)) {
    throw const FormatException('Invalid save path');
  }
  return target;
}

Future<void> _replace(
  _Locations roots,
  _Archive? old,
  _Archive incoming,
) async {
  incoming.validate(roots);
  if ((await _Archive.read(roots))?.digest != old?.digest) {
    throw const SaveConflict();
  }
  final token = _nonce();
  final staged = <String, File>{};
  final previous = <String, File>{};
  final installed = <File>[];
  final changed = <String>[];
  try {
    for (final entry in incoming.items.entries) {
      if (roots.registry.containsKey(entry.key)) continue;
      final target = _target(roots, entry.key);
      await _noLinks(target);
      final directory = File(target).parent;
      await directory.create(recursive: true);
      final temp = File('$target.$token.part');
      await temp.create(exclusive: true);
      staged[target] = temp;
      await temp.writeAsBytes(entry.value, flush: true);
    }
    if (old != null) {
      for (final name in old.items.keys) {
        if (roots.registry.containsKey(name)) continue;
        final target = _target(roots, name);
        await _noLinks(target);
        previous[target] = await File(target).rename('$target.$token.previous');
      }
    }
    for (final move in staged.entries) {
      await _noLinks(move.key);
      if (await FileSystemEntity.type(move.key, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SaveConflict();
      }
      installed.add(await move.value.rename(move.key));
    }
    for (final entry in roots.registry.entries) {
      final slot = entry.value;
      final next = incoming.items[entry.key];
      final prior = old?.items[entry.key];
      // A device without registry support may publish a file-only save.
      // Missing values never authorize removing a player's local setting.
      if (next == null) continue;
      if (prior != null && next.first != prior.first) {
        throw const FormatException('Registry type mismatch');
      }
      changed.add(entry.key);
      await roots.store!.write(slot.key, slot.name, next);
    }
  } catch (_) {
    // A failed registry process may have committed its last write. Try every
    // rollback even if access to a different file or value has been revoked.
    var incomplete = false;
    for (final file in installed.reversed) {
      try {
        await file.delete();
      } on FileSystemException {
        incomplete = true;
      }
    }
    for (final backup in previous.entries) {
      try {
        await backup.value.rename(backup.key);
      } on FileSystemException {
        incomplete = true;
      }
    }
    for (final name in changed.reversed) {
      final slot = roots.registry[name]!;
      try {
        final current = await roots.store!.read(slot.key, slot.name);
        final prior = old?.items[name];
        if (_sameValue(current, prior)) continue;
        if (!_sameValue(current, incoming.items[name])) {
          incomplete = true;
          continue;
        }
        await roots.store!.write(slot.key, slot.name, prior);
      } on Object {
        incomplete = true;
      }
    }
    if (incomplete) throw StateError('Save rollback requires recovery');
    rethrow;
  } finally {
    for (final file in staged.values) {
      if (await file.exists()) await file.delete();
    }
  }
  for (final backup in previous.values) {
    await backup.delete();
  }
}

bool _sameValue(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return a == b;
  return sha256.convert(a) == sha256.convert(b);
}
