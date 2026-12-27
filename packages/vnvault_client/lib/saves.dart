/// Versioned save transfer, conflict handling and local recovery.
///
/// Use [SaveSync] for one game at a time. On [SaveConflict], check the
/// current history and any [SaveConflict.preserved] branch before choosing
/// a revision. On [SaveRecoveryRequired], keep local files and backups intact
/// and complete recovery before retrying.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'src/saves/ludusavi_rules.dart';
import 'src/saves/save_archive.dart';
import 'src/saves/save_marker_store.dart';
import 'src/saves/save_remote_client.dart';
import 'src/saves/save_scanner.dart';
import 'src/saves/save_transaction.dart';
import 'src/storage_paths.dart';
import 'vnvault_client.dart';

export 'src/save_recovery.dart' show SaveRecoveryRequired;
export 'src/saves/ludusavi_rules.dart' show LudusaviRules;
export 'src/saves/save_archive.dart' show SaveConflict, SaveSnapshot;
export 'src/saves/save_registry.dart' show SaveRegistry;
export 'src/saves/save_remote_client.dart' show SaveRequest;
export 'src/saves/save_scanner.dart' show ludusaviRules;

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

  SaveSyncConfig copyWith({String? profile}) => SaveSyncConfig(
    prefix: prefix,
    windowsProfile: windowsProfile,
    title: title,
    wineUser: wineUser,
    stateDirectory: stateDirectory,
    trustedMount: trustedMount,
    verifyStorage: verifyStorage,
    verifyCleanup: verifyCleanup,
    profile: profile ?? this.profile,
    extraDirectories: extraDirectories,
    packagedFiles: packagedFiles,
    locations: locations,
    rules: rules,
  );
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
         config: config.copyWith(
           profile: '${client.host}|${config.profile ?? "default"}',
         ),
       );

  SaveSync.withRequest(
    SaveRequest send,
    this.id,
    String gameDirectory, {
    SaveSyncConfig config = const SaveSyncConfig(),
  }) : _remote = SaveRemoteClient(send, id),
       _paths = StoragePaths(
         config.trustedMount,
         verifyStorage: config.verifyStorage,
         verifyCleanup: config.verifyCleanup,
       ),
       _windowsProfile = config.windowsProfile ?? config.rules?.windowsProfile,
       _game = p.normalize(p.absolute(gameDirectory)),
       _packaged = PackagedFiles(gameDirectory, config.packagedFiles),
       _rules = switch (config.rules) {
         final ParsedLudusaviRules parsed => parsed,
         null => null,
       },
       _extra = Map.of(config.locations),
       _markerFile = File(
         p.join(
           p.absolute(
             config.stateDirectory ?? p.join(gameDirectory, '.vnvault-sync'),
           ),
           '${sha256.convert(utf8.encode(jsonEncode([config.profile ?? 'default', id])))}.json',
         ),
       ) {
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

  final SaveRemoteClient _remote;
  final int id;
  final StoragePaths _paths;
  final String? _windowsProfile;
  final File _markerFile;
  late final SaveMarkerStore _markers = SaveMarkerStore(_markerFile, _paths);
  final String _game;
  final PackagedFiles _packaged;
  final Map<String, String> _extra;
  final ParsedLudusaviRules? _rules;
  SaveMarkerVersion? _launched;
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

  Future<List<SaveSnapshot>> history() => _remote.history();

  Future<SaveSnapshot> _upload(SaveArchive archive, String? parent) =>
      _remote.upload(archive, parent, verifyState: _markers.verify);

  Future<SaveSnapshot?> beforeLaunch() => _runExclusive(() async {
    if (_started) throw StateError('A game session is already open');
    final base = await _markers.read();
    final snapshots = await history();
    final remote = snapshots.where((s) => s.current).firstOrNull;
    final roots = await _locations();
    final local = await readSaveArchive(roots);
    SaveSnapshot? selected;
    if (remote == null) {
      if (local != null) selected = await _markers.write(await _upload(local, null));
    } else if (local?.digest == remote.digest) {
      selected = await _markers.write(remote);
    } else if (local == null || local.digest == base?.digest) {
      final incoming = await _remote.download(remote);
      await SaveTransaction(roots, local, incoming).execute();
      selected = await _markers.write(remote);
    } else {
      // Retrying the same unresolved conflict must not consume more quota.
      if (base?.id != remote.id) {
        final branch = snapshots
            .where((s) => s.conflict && s.digest == local.digest)
            .firstOrNull;
        if (branch != null) throw SaveConflict(preserved: branch);
      }
      selected = await _markers.write(await _upload(local, base?.id));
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
    return _markers.write(await _upload(local, _launched?.id));
  });

  Future<SaveSnapshot> keepLocal({List<SaveSnapshot>? reviewedHistory}) =>
      _runExclusive(() async {
        if (_started) {
          throw StateError('Close the game before resolving a save');
        }
        final all = await _remote.checkedHistory(reviewedHistory);
        final remote = all.where((s) => s.current).firstOrNull;
        final local = await readSaveArchive(await _locations());
        if (local == null) throw StateError('No local saves');
        if (remote != null && local.digest == remote.digest) {
          return _markers.write(remote);
        }
        return _markers.write(await _upload(local, remote?.id));
      });

  /// Promote a prior snapshot as a new version. Preserve divergent local
  /// data as a separate branch before replacing any files on disk.
  Future<SaveSnapshot> restore(
    String revision, {
    List<SaveSnapshot>? reviewedHistory,
  }) => _runExclusive(() async {
    if (_started) throw StateError('Close the game before restoring a save');
    final all = await _remote.checkedHistory(reviewedHistory);
    final head = all.singleWhere((s) => s.current);
    final source = all.singleWhere((s) => s.id == revision);
    final roots = await _locations();
    final incoming = await _remote.download(source);
    await roots.resolveExactKinds();
    roots.validateArchive(incoming);
    final local = await readSaveArchive(roots);
    if (local != null && !all.any((s) => s.digest == local.digest)) {
      await _upload(local, null);
    }
    // Commit on the server before swapping local disk: divergent local saves
    // are already uploaded above, and mutating local files first would risk
    // an unsafe rollback if the network drops or the commit conflicts.
    // Promoting a past version checks its parent at commit. Restoring the
    // current version has no commit, so check again after the download.
    if (source.current) await _remote.checkedHistory(all);
    final selected = source.current ? head : await _upload(incoming, head.id);
    if (!selected.current) throw SaveConflict(preserved: selected);
    await SaveTransaction(roots, local, incoming).execute();
    return _markers.write(selected);
  });

  /// Check only the state location for a pending restore. Safe for offline
  /// launch and updates even when automatic synchronization is disabled.
  Future<void> checkRecovery() => _markers.verify();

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
    await _markers.verify();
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
          p.isWithin(root, _markers.path) ||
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
      _markers.path,
      _packaged,
      _paths,
    );
  }
}
