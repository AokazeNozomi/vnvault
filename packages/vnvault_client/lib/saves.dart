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
import 'package:path/path.dart' as p;

import 'src/save_paths.dart';
import 'src/save_recovery.dart';
import 'src/saves/ludusavi_rules.dart';
import 'src/saves/save_archive.dart';
import 'src/saves/save_scanner.dart';
import 'src/saves/save_transaction.dart';
import 'src/storage_paths.dart';
import 'validation.dart';
import 'vnvault_client.dart';

export 'src/save_recovery.dart' show SaveRecoveryRequired;
export 'src/saves/ludusavi_rules.dart' show LudusaviRules;
export 'src/saves/save_archive.dart' show SaveConflict, SaveSnapshot;
export 'src/saves/save_registry.dart' show SaveRegistry;
export 'src/saves/save_scanner.dart' show ludusaviRules;

typedef SaveRequest = Future<String> Function(int id, String request);
typedef _Version = ({String id, String digest});

/// Configuration for a [SaveSync] session.
final class SaveSyncConfig {
  const SaveSyncConfig({
    this.prefix,
    this.windowsProfile,
    this.title,
    this.wineUser = 'steamuser',
    this.stateDirectory,
    this.trustedMount,
    this.verifyStorage,
    this.verifyCleanup,
    this.profile,
    this.extraDirectories = const [],
    this.packagedFiles = const {},
    this.locations = const {},
    this.rules,
  });

  final String? prefix;
  final String? windowsProfile;
  final String? title;
  final String wineUser;
  final String? stateDirectory;
  final Directory? trustedMount;
  final Future<void> Function()? verifyStorage;
  final Future<void> Function()? verifyCleanup;
  final String? profile;
  final List<String> extraDirectories;
  final Set<String> packagedFiles;
  final Map<String, String> locations;
  final LudusaviRules? rules;
}

/// Create once per game session. Keep stateDirectory on the same side of the
/// privacy boundary as the game. Use a distinct profile for each account.
/// For a verified private volume, pass its mount as trustedMount. All save
/// locations and the local marker must then be direct paths on that volume.
final class SaveSync {
  SaveSync(
    Client client,
    int id,
    String gameDirectory, {
    SaveSyncConfig config = const SaveSyncConfig(),
  }) : this.withRequest(
         (game, body) => client.save.sync(game, body),
         id,
         gameDirectory,
         config: SaveSyncConfig(
           prefix: config.prefix,
           windowsProfile: config.windowsProfile,
           title: config.title,
           wineUser: config.wineUser,
           stateDirectory: config.stateDirectory,
           trustedMount: config.trustedMount,
           verifyStorage: config.verifyStorage,
           verifyCleanup: config.verifyCleanup,
           profile: '${client.host}|${config.profile ?? "default"}',
           extraDirectories: config.extraDirectories,
           packagedFiles: config.packagedFiles,
           locations: config.locations,
           rules: config.rules,
         ),
       );

  SaveSync.withRequest(
    this._send,
    this.id,
    String gameDirectory, {
    SaveSyncConfig config = const SaveSyncConfig(),
  }) : _paths = StoragePaths(
         config.trustedMount,
         verifyStorage: config.verifyStorage,
         verifyCleanup: config.verifyCleanup,
       ),
       _windowsProfile = config.windowsProfile ?? config.rules?.windowsProfile,
       _game = p.normalize(p.absolute(gameDirectory)),
       _packaged = PackagedFiles(gameDirectory, config.packagedFiles),
       _rules = config.rules,
       _state = File(
         p.join(
           p.absolute(
             config.stateDirectory ?? p.join(gameDirectory, '.vnvault-sync'),
           ),
           '${sha256.convert(utf8.encode(jsonEncode([config.profile ?? 'default', id])))}.json',
         ),
       ),
       _extra = Map.of(config.locations) {
    if (id < 1) throw ArgumentError('Invalid game ID');
    final redirected = _windowsProfile;
    final rules = _rules;
    final ruleProfile = rules?.windowsProfile;
    if (redirected != null &&
        (!_paths.mounted ||
            config.prefix != null ||
            !_paths.contains(redirected) ||
            ruleProfile != null && !p.equals(ruleProfile, redirected))) {
      throw ArgumentError('Expected a private Windows profile on the mount');
    }
    if (_paths.mounted && rules != null && rules.registry.isNotEmpty) {
      throw UnsupportedError('Private saves cannot access the registry');
    }
    for (final directory in config.extraDirectories) {
      final parts = p.split(directory);
      if (parts.isEmpty || p.isAbsolute(directory)) {
        throw ArgumentError('Expected a game-relative directory');
      }
      for (final part in parts) {
        validateSaveSegment(part);
      }
      _extra['extra-${saveRuleKey(directory.replaceAll(r'\', '/'))}'] = p.join(
        _game,
        directory,
      );
    }
    if (rules != null && !p.equals(_game, rules.game)) {
      throw ArgumentError('Ludusavi rules belong to another installation');
    }
    final title = config.title;
    if (rules == null &&
        title != null &&
        isValidSaveSegment(title) &&
        (config.prefix != null ||
            redirected != null ||
            Platform.isWindows && !_paths.mounted)) {
      final roots = windowsSaveRoots(
        config.prefix,
        config.wineUser,
        redirected,
      );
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
  final PackagedFiles _packaged;
  final Map<String, String> _extra;
  final LudusaviRules? _rules;
  _Version? _launched;
  bool _started = false;
  bool _busy = false;

  Future<T> _runExclusive<T>(Future<T> Function() action) async {
    if (_busy) throw StateError('Save operation already in progress');
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }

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
    return data.map(SaveSnapshot.fromMap).toList();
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
    if (!isSha256Hex(version.id) || !isSha256Hex(version.digest)) {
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

  Future<SaveSnapshot> _upload(SaveArchive archive, String? parent) async {
    await _verifyState();
    final start = await _request({
      'op': 'begin',
      'bytes': archive.data.length,
      'digest': archive.digest,
      'files': archive.items.length,
      'parent': parent,
    });
    final revision = start['id'] as String;
    if (!isSha256Hex(revision)) {
      throw const FormatException('Invalid save revision');
    }
    for (var at = 0; at < archive.data.length; at += saveChunkSize) {
      final bytes = Uint8List.sublistView(
        archive.data,
        at,
        min(archive.data.length, at + saveChunkSize),
      );
      await _request({
        'op': 'write',
        'id': revision,
        'part': at ~/ saveChunkSize,
        'payload': base64Encode(bytes),
      });
    }
    await _verifyState();
    final record = SaveSnapshot.fromMap(
      await _request({'op': 'commit', 'id': revision}),
    );
    if (record.digest != archive.digest || record.id != revision) {
      throw const FormatException('Save upload failed');
    }
    return record;
  }

  Future<SaveArchive> _download(SaveSnapshot snapshot) async {
    final bytes = BytesBuilder(copy: false);
    for (var at = 0; at < snapshot.bytes; at += saveChunkSize) {
      final response = await _request({
        'op': 'read',
        'id': snapshot.id,
        'part': at ~/ saveChunkSize,
      });
      final chunk = base64Decode(response['payload'] as String);
      if (chunk.length != min(saveChunkSize, snapshot.bytes - at)) {
        throw const FormatException('Invalid save block');
      }
      bytes.add(chunk);
    }
    final data = bytes.takeBytes();
    if (sha256.convert(data).toString() != snapshot.digest) {
      throw const FormatException('Save integrity check failed');
    }
    return SaveArchive.unpack(data, snapshot.files);
  }

  Future<SaveSnapshot?> beforeLaunch() => _runExclusive(() async {
    if (_started) throw StateError('A game session is already open');
    final base = await _base();
    final snapshots = await history();
    final remote = snapshots.where((s) => s.current).firstOrNull;
    final roots = await _locations();
    final local = await readSaveArchive(roots);
    SaveSnapshot? selected;
    if (remote == null) {
      if (local != null) selected = await _mark(await _upload(local, null));
    } else if (local?.digest == remote.digest) {
      selected = await _mark(remote);
    } else if (local == null || local.digest == base?.digest) {
      final incoming = await _download(remote);
      await SaveTransaction(roots, local, incoming).execute();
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
  });

  /// Keep the starting revision even if another process updates the marker.
  Future<SaveSnapshot?> afterExit() => _runExclusive(() async {
    if (!_started) {
      throw StateError('Call beforeLaunch before recording a save');
    }
    _started = false;
    final local = await readSaveArchive(await _locations());
    if (local == null || local.digest == _launched?.digest) return null;
    return _mark(await _upload(local, _launched?.id));
  });

  Future<SaveSnapshot> keepLocal({List<SaveSnapshot>? reviewedHistory}) =>
      _runExclusive(() async {
        if (_started) {
          throw StateError('Close the game before resolving a save');
        }
        final all = await _checkedHistory(reviewedHistory);
        final remote = all.where((s) => s.current).firstOrNull;
        final local = await readSaveArchive(await _locations());
        if (local == null) throw StateError('No local saves');
        if (remote != null && local.digest == remote.digest) {
          return _mark(remote);
        }
        return _mark(await _upload(local, remote?.id));
      });

  /// Promote a prior snapshot as a new version. Preserve divergent local
  /// data as a separate branch before replacing any files on disk.
  Future<SaveSnapshot> restore(
    String revision, {
    List<SaveSnapshot>? reviewedHistory,
  }) => _runExclusive(() async {
    if (_started) throw StateError('Close the game before restoring a save');
    final all = await _checkedHistory(reviewedHistory);
    final head = all.singleWhere((s) => s.current);
    final source = all.singleWhere((s) => s.id == revision);
    final roots = await _locations();
    final incoming = await _download(source);
    await roots.resolveExactKinds();
    roots.validateArchive(incoming);
    final local = await readSaveArchive(roots);
    if (local != null && !all.any((s) => s.digest == local.digest)) {
      await _upload(local, null);
    }
    // Promoting a past version checks its parent at commit. Restoring the
    // current version has no commit, so check again after the download.
    if (source.current) await _checkedHistory(all);
    final selected = source.current ? head : await _upload(incoming, head.id);
    if (!selected.current) throw SaveConflict(preserved: selected);
    await SaveTransaction(roots, local, incoming).execute();
    return _mark(selected);
  });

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

  Future<SaveLocations> _locations({bool embeddedOnly = false}) async {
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
      validateSaveSegment(entry.key);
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
    final files = <String, SaveFileRule>{
      for (final root in roots.entries) root.key: SaveFileRule(root.value),
    };
    final rules = _rules;
    if (rules != null) {
      for (final rule in rules.files.entries) {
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
    return SaveLocations(
      files,
      rules?.registry ?? const {},
      rules?.store,
      _state.path,
      _packaged,
      _paths,
    );
  }
}
