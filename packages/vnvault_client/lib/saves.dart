/// Versioned save transfer, conflict handling and local recovery.
///
/// Use [SaveSync] for one game at a time. On [SaveConflict], check the
/// current history and any [SaveConflict.preserved] branch before choosing
/// a revision. On [SaveRecoveryRequired], keep local files and backups intact
/// and complete recovery before retrying.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'save_recovery.dart';
import 'src/save_paths.dart';
import 'src/storage_paths.dart';
import 'vnvault_client.dart';

export 'save_recovery.dart' show SaveRecoveryRequired;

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
/// For a verified private volume, pass its mount as trustedMount. All save
/// locations and the local marker must then be direct paths on that volume.
final class SaveSync {
  SaveSync(
    Client client,
    int id,
    String gameDirectory, {
    String? prefix,
    String? windowsProfile,
    String? title,
    String wineUser = 'steamuser',
    String? stateDirectory,
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    String? profile,
    List<String> extraDirectories = const [],
    Set<String> packagedFiles = const {},
    Map<String, String> locations = const {},
    LudusaviRules? rules,
  }) : this.withRequest(
         (game, body) => client.save.sync(game, body),
         id,
         gameDirectory,
         stateDirectory: stateDirectory,
         trustedMount: trustedMount,
         verifyStorage: verifyStorage,
         verifyCleanup: verifyCleanup,
         profile: '${client.host}|${profile ?? "default"}',
         extraDirectories: extraDirectories,
         packagedFiles: packagedFiles,
         locations: locations,
         rules: rules,
         prefix: prefix,
         windowsProfile: windowsProfile,
         title: title,
         wineUser: wineUser,
       );

  SaveSync.withRequest(
    this._send,
    this.id,
    String gameDirectory, {
    String? prefix,
    String? windowsProfile,
    String? title,
    String wineUser = 'steamuser',
    String? stateDirectory,
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    String profile = 'default',
    List<String> extraDirectories = const [],
    Set<String> packagedFiles = const {},
    Map<String, String> locations = const {},
    LudusaviRules? rules,
  }) : _paths = StoragePaths(
         trustedMount,
         verifyStorage: verifyStorage,
         verifyCleanup: verifyCleanup,
       ),
       _windowsProfile = windowsProfile ?? rules?._windowsProfile,
       _game = p.normalize(p.absolute(gameDirectory)),
       _packaged = _PackagedFiles(gameDirectory, packagedFiles),
       _rules = rules,
       _state = File(
         p.join(
           p.absolute(stateDirectory ?? p.join(gameDirectory, '.vnvault-sync')),
           '${sha256.convert(utf8.encode(jsonEncode([profile, id])))}.json',
         ),
       ),
       _extra = Map.of(locations) {
    if (id < 1) throw ArgumentError('Invalid game ID');
    final redirected = _windowsProfile;
    if (redirected != null &&
        (!_paths.mounted ||
            prefix != null ||
            !_paths.contains(redirected) ||
            rules?._windowsProfile != null &&
                !p.equals(rules!._windowsProfile!, redirected))) {
      throw ArgumentError('Expected a private Windows profile on the mount');
    }
    if (_paths.mounted && rules?._registry.isNotEmpty == true) {
      throw UnsupportedError('Private saves cannot access the registry');
    }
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
        (prefix != null ||
            redirected != null ||
            Platform.isWindows && !_paths.mounted)) {
      final roots = _windows(prefix, wineUser, redirected);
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
  final StoragePaths _paths;
  final String? _windowsProfile;
  final File _state;
  final String _game;
  final _PackagedFiles _packaged;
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

  // A second device can publish a new version while a confirmation dialog
  // is open. Never promote the selected save on top of an unseen version.
  Future<List<SaveSnapshot>> _checkedHistory(
    List<SaveSnapshot>? reviewed,
  ) async {
    final all = await history();
    if (reviewed != null &&
        reviewed.where((s) => s.current).firstOrNull?.id !=
            all.where((s) => s.current).firstOrNull?.id) {
      throw const SaveConflict();
    }
    return all;
  }

  Future<_Version?> _base() async {
    await _verifyState();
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

  Future<void> _verifyState({bool create = false}) async {
    await _paths.verify();
    await _paths.check(_state.path, createParents: create);
    if (await FileSystemEntity.type(
          '${_state.path}.restore',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      throw const SaveRecoveryRequired();
    }
  }

  Future<SaveSnapshot> _mark(SaveSnapshot snapshot) async {
    if (snapshot.conflict || !snapshot.current) {
      throw SaveConflict(preserved: snapshot);
    }
    await _verifyState(create: true);
    final temp = File('${_state.path}.${saveNonce()}.part');
    await _paths.check(temp.path);
    await temp.create(exclusive: true);
    try {
      await temp.writeAsString(
        jsonEncode({'id': snapshot.id, 'digest': snapshot.digest}),
        flush: true,
      );
      await _paths.check(temp.path);
      await _verifyState();
      await temp.rename(_state.path);
    } catch (_) {
      await _paths.verifyForCleanup();
      await _paths.check(temp.path);
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
    return snapshot;
  }

  Future<SaveSnapshot> _upload(_Archive archive, String? parent) async {
    await _verifyState();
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
    await _verifyState();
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

  Future<SaveSnapshot> keepLocal({List<SaveSnapshot>? reviewedHistory}) async {
    if (_started) throw StateError('Close the game before resolving a save');
    final all = await _checkedHistory(reviewedHistory);
    final remote = all.where((s) => s.current).firstOrNull;
    final local = await _Archive.read(await _locations());
    if (local == null) throw StateError('No local saves');
    if (remote != null && local.digest == remote.digest) return _mark(remote);
    return _mark(await _upload(local, remote?.id));
  }

  /// Promote a prior snapshot as a new version. Preserve divergent local
  /// data as a separate branch before replacing any files on disk.
  Future<SaveSnapshot> restore(
    String revision, {
    List<SaveSnapshot>? reviewedHistory,
  }) async {
    if (_started) throw StateError('Close the game before restoring a save');
    final all = await _checkedHistory(reviewedHistory);
    final head = all.singleWhere((s) => s.current);
    final source = all.singleWhere((s) => s.id == revision);
    final roots = await _locations();
    final incoming = await _download(source);
    incoming.validate(roots);
    final local = await _Archive.read(roots);
    if (local != null && !all.any((s) => s.digest == local.digest)) {
      await _upload(local, null);
    }
    // Promoting a past version checks its parent at commit. Restoring the
    // current version has no commit, so check again after the download.
    if (source.current) await _checkedHistory(all);
    final selected = source.current ? head : await _upload(incoming, head.id);
    if (!selected.current) throw SaveConflict(preserved: selected);
    await _replace(roots, local, incoming);
    return _mark(selected);
  }

  /// Check only the state location for a pending restore. Safe for offline
  /// launch and updates even when automatic synchronization is disabled.
  Future<void> checkRecovery() => _verifyState();

  /// Check approved filesystem roots without opening any saves or registry
  /// values and without contacting the server.
  Future<void> validateLocations() async {
    await _locations();
  }

  /// Additional player files to carry across build changes. This never
  /// reads registry values, scans an external profile, or calls the server.
  Future<List<String>> additionalGameFiles() async {
    final roots = await _locations(embeddedOnly: true);
    final files = await roots.listFiles();
    return [
      for (final file in files.values)
        p.split(p.relative(file.path, from: _game)).join('/'),
    ];
  }

  Future<_Locations> _locations({bool embeddedOnly = false}) async {
    await _verifyState();
    await _paths.check(_game);
    if (_windowsProfile case final String profile) await _paths.check(profile);
    final game = Directory(_game);
    if (!await game.exists()) throw StateError('Game directory unavailable');
    final roots = <String, String>{};
    final children = _rules == null && !embeddedOnly
        ? await game.list(followLinks: false).toList()
        : <FileSystemEntity>[];
    for (final root in ['Saves', 'Save', 'savedata']) {
      if (_rules != null || embeddedOnly) break;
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
      if (embeddedOnly && !p.isWithin(_game, root)) continue;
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
      await _paths.check(root);
    }
    final files = <String, _FileRule>{
      for (final root in roots.entries) root.key: _FileRule(root.value),
    };
    final rules = _rules;
    if (rules != null) {
      for (final rule in rules._files.entries) {
        if (embeddedOnly &&
            !p.equals(_game, rule.value.path) &&
            !p.isWithin(_game, rule.value.path)) {
          continue;
        }
        if (files.containsKey(rule.key)) {
          throw ArgumentError('Duplicate save label');
        }
        await _paths.check(rule.value.path);
        files[rule.key] = rule.value;
      }
    }
    return _Locations(
      files,
      rules?._registry ?? const {},
      rules?._store,
      _state.path,
      _packaged,
      _paths,
    );
  }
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

Map<String, String> _windows(
  String? prefix,
  String wineUser,
  String? windowsProfile,
) {
  _segment(wineUser);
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
    ..._windows(prefix, wineUser, windowsProfile),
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
    result['manifest-${_key(key)}'] = p.joinAll([root, ...parts.skip(1)]);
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
  final Map<String, _FileRule> _files;
  final Map<String, _Slot> _registry;
  final SaveRegistry? _store;

  /// The exact supported entries from the manifest, for approval before sync.
  final List<String> filePatterns;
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
class _PackagedFiles {
  _PackagedFiles(String game, Set<String> paths)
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

class _Locations {
  _Locations(
    this.files,
    this.registry,
    this.store,
    this.marker,
    this.packaged,
    this.paths,
  );
  final Map<String, _FileRule> files;
  final Map<String, _Slot> registry;
  final SaveRegistry? store;
  final String marker;
  final _PackagedFiles packaged;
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
        if (selected.length > _maxFiles) {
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
    ..._windows(prefix, wineUser, windowsProfile),
  };
  final files = <String, _FileRule>{};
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
                !_validSegment(part.replaceAll(RegExp(r'[*?]'), 'x')) ||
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
      patterns.add(key);
    }
  }
  final values = <String, _Slot>{};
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
    windowsProfile,
    files,
    values,
    values.isEmpty ? null : registryStore ?? _WindowsRegistry(),
    List.unmodifiable(patterns),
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
  // One process per snapshot read. Keep writes individual so rollback can
  // tell exactly which approved values may have been changed.
  Future<List<Uint8List?>> readAll(Iterable<_Slot> slots) async {
    final rows = await _invoke([
      for (final slot in slots)
        {'key': slot.key, 'name': slot.name, 'write': false},
    ]);
    return [for (final row in rows) row == '-' ? null : base64Decode(row)];
  }

  @override
  Future<Uint8List?> read(String key, String name) async {
    final result = (await readAll([(key: key, name: name)])).single;
    if (result != null) _validateRegistry(result);
    return result;
  }

  @override
  Future<void> write(String key, String name, Uint8List? value) async {
    if (value != null) _validateRegistry(value);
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
          isUnsafeSaveExtension(lower)) {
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
    final files = await roots.listFiles();
    final registry = <String, Uint8List>{};
    final batch = switch (roots.store) {
      final _WindowsRegistry store => await store.readAll(
        roots.registry.values,
      ),
      _ => null,
    };
    var index = 0;
    for (final entry in roots.registry.entries) {
      final slot = entry.value;
      final value = batch == null
          ? await roots.store!.read(slot.key, slot.name)
          : batch[index++];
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
      if (file != null) await roots.paths.check(file.path);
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
  if (!p.isWithin(root, target) || roots.packaged.conflicts(target)) {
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
  await roots.paths.verify();
  await roots.paths.check(roots.marker);
  if ((await _Archive.read(roots))?.digest != old?.digest) {
    throw const SaveConflict();
  }
  final token = saveNonce();
  final staged = <String, File>{};
  final digests = <String, Digest>{};
  final files = SaveFileChanges();
  final changed = <String>[];
  final journal = File('${roots.marker}.restore');
  var ownsJournal = false;

  Future<void> finishCleanup() async {
    await roots.paths.verifyForCleanup();
    for (final file in staged.values) {
      await roots.paths.check(file.path);
      if (await file.exists()) await file.delete();
    }
    // Delete last. A missing volume or a failed rollback leaves the next
    // session blocked even if exact-file rules cannot see hidden backups.
    if (ownsJournal) {
      await roots.paths.check(journal.path);
      await journal.delete();
    }
  }

  try {
    for (final entry in incoming.items.entries) {
      if (roots.registry.containsKey(entry.key)) continue;
      final target = _target(roots, entry.key);
      await roots.paths.check(target, createParents: true);
      final temp = File(saveScratch(target, token, 'part'));
      await roots.paths.check(temp.path);
      await temp.create(exclusive: true);
      staged[target] = temp;
      digests[target] = sha256.convert(entry.value);
      await temp.writeAsBytes(entry.value, flush: true);
    }
    await roots.paths.verify();
    await roots.paths.check(journal.path, createParents: true);
    try {
      await journal.create(exclusive: true);
    } on PathExistsException {
      throw const SaveRecoveryRequired();
    }
    ownsJournal = true;
    await journal.writeAsString(token, flush: true);
    await roots.paths.verify();
    if (old != null) {
      for (final name in old.items.keys) {
        if (roots.registry.containsKey(name)) continue;
        final target = _target(roots, name);
        await roots.paths.check(target);
        final backup = saveScratch(target, token, 'previous');
        await roots.paths.check(backup);
        if (await File(backup).exists()) throw const SaveRecoveryRequired();
        final moved = await File(target).rename(backup);
        files.previous[target] = moved;
        // A save can change after the initial scan while downloads are
        // staged. Restore those exact bytes instead of discarding progress.
        if (await sha256.bind(moved.openRead()).single !=
            sha256.convert(old.items[name]!)) {
          throw const SaveConflict();
        }
      }
    }
    if (files.previous.isNotEmpty) await roots.paths.verify();
    for (final move in staged.entries) {
      await roots.paths.check(move.value.path);
      await roots.paths.check(move.key);
      if (await FileSystemEntity.type(move.key, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SaveConflict();
      }
      files.installed[await move.value.rename(move.key)] = digests[move.key]!;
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
    await roots.paths.verify();
  } catch (_) {
    // A failed registry process may have committed its last write. Try every
    // rollback even if access to a different file or value has been revoked.
    var incomplete = !await files.undo(roots.paths);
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
    if (incomplete) throw const SaveRecoveryRequired();
    await finishCleanup();
    rethrow;
  }
  await roots.paths.verifyForCleanup();
  for (final backup in files.previous.values) {
    await roots.paths.check(backup.path);
    await backup.delete();
  }
  await finishCleanup();
}

bool _sameValue(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return a == b;
  return sha256.convert(a) == sha256.convert(b);
}
