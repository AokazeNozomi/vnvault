import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault_client/saves.dart';

import '../../core/profile.dart';
import '../connections/connection_controller.dart';
import '../library/library_model.dart';
import 'runtime.dart';

part 'save_locations.dart';

enum HostState { idle, suspended, running, waiting }

/// Only authenticated, live records for the current connection can be used.
class StreamHost {
  const StreamHost._(
    this.id,
    this.name,
    this.entry,
    this.state,
    this.generation,
  );

  final String id, name, generation;
  final int? entry;
  final HostState state;

  bool get needsTakeover =>
      state == HostState.running || state == HostState.waiting;

  static bool connected(LibraryConnection server) =>
      server.online && !(GameRuntime.supported && server.runtime.locked);

  static Future<List<StreamHost>> list(LibraryConnection server) async {
    if (!connected(server)) return const [];
    final records = objects(jsonDecode(await server.client.play.hosts()));
    if (!connected(server)) return const [];
    final hosts = <StreamHost>[];
    for (final row in records) {
      final id = label(row['id']);
      final name = label(row['name']);
      if (row['online'] != true || id.isEmpty) continue;
      final state = HostState.values
          .where((s) => s.name == row['state'])
          .firstOrNull;
      if (state == null ||
          (row['status'] != null && row['status'] != state.name)) {
        continue;
      }
      final entry = row['entryId'];
      final generation = label(row['generation']);
      if (state != HostState.idle && generation.isEmpty) continue;
      if (state == HostState.idle
          ? entry != null
          : entry is! int || entry <= 0) {
        continue;
      }
      hosts.add(
        StreamHost._(
          id,
          name.isEmpty ? id : name,
          entry as int?,
          state,
          generation,
        ),
      );
    }
    return hosts;
  }
}

class Launcher {
  Launcher(this.server, this.novel, this.prefs);
  final LibraryConnection server;
  final Novel novel;
  final Preferences prefs;
  int get id => novel.id;
  String get prefix => p.join(server.home.path, 'prefixes', id.toString());
  Future<File> executable() async =>
      await server.installer.executable(id) ??
      (throw StateError('Install missing'));

  Future<SaveSync> saves() async {
    final saved = await savedLocations();
    return (await _prepare(saved.locations, acceptedDigest: saved.digest)).sync;
  }

  bool get supportsRegistry => Platform.isWindows && !server.runtime.private;

  static String _syncDirectory(LibraryConnection server, int id) =>
      p.join(server.home.path, 'sync', id.toString());

  // An interrupted restore can leave only a journal in the profile. Check it
  // even when offline play or automatic save discovery skips normal sync.
  static Future<void> _checkRecovery(
    LibraryConnection server,
    int id,
    String installation,
  ) => SaveSync(
    server.client,
    id,
    installation,
    stateDirectory: _syncDirectory(server, id),
    trustedMount: server.trustedMount,
    verifyStorage: server.verifyStorage,
  ).checkRecovery();

  /// Re-evaluate the approved paths relative to each build's executable.
  /// Installation and rollback already hold the game's exclusive lock.
  static Future<List<String>> extraSaveFiles(
    LibraryConnection server,
    int id,
    Directory release,
    String executable,
  ) async {
    await _checkRecovery(server, id, release.path);
    final title = await server.database.title(id);
    if (title == null) return const [];
    final launcher = Launcher(
      server,
      Novel(id, title.name, title.folder, true, const {}),
      server.preferences,
    );
    final saved = await launcher.savedLocations();
    if (saved.locations.automatic) return const [];
    final relative = p.posix.dirname(executable);
    final directory = p.normalize(p.join(release.path, relative));
    if (!p.equals(directory, release.path) &&
        !p.isWithin(release.path, directory)) {
      throw SaveLocationError.folder;
    }
    final result = await launcher._prepare(
      saved.locations,
      acceptedDigest: saved.digest,
      installation: directory,
    );
    return [
      for (final name in await result.sync.additionalGameFiles())
        p.posix.normalize(p.posix.join(relative, name)),
    ];
  }

  Future<({SaveLocations locations, String digest})> savedLocations() =>
      server.track(() async {
        final stored = await server.database.mapping(id, novel.folder);
        return (
          digest: stored?.manifestDigest ?? '',
          locations: SaveLocations(
            path: stored?.manifestPath ?? '',
            title: stored?.manifestTitle ?? '',
            folders: stored?.extraDirectories ?? '',
            registry: stored?.registryValues ?? '',
          ),
        );
      });

  Future<SaveReview> reviewLocations(SaveLocations input) =>
      server.exclusive(id, () async {
        try {
          final result = await _prepare(input);
          await result.sync.validateLocations();
          return result.review;
        } on ArgumentError {
          throw SaveLocationError.folder;
        } on FormatException {
          throw SaveLocationError.folder;
        }
      });

  Future<void> saveLocations(SaveReview review) => server.exclusive(
    id,
    () async {
      final locations = review.locations;
      if (!locations.automatic) {
        // A manifest can change between review and confirmation.
        final result = await _prepare(locations, acceptedDigest: review.digest);
        await result.sync.validateLocations();
      }
      if (server.closed || server.runtime.locked) {
        throw StateError('Connection unavailable');
      }
      await server.database.setMapping(
        id,
        novel.folder,
        locations.path,
        locations.title,
        manifestDigest: review.digest,
        extraDirectories: locations.folders,
        registryValues: locations.registry,
      );
    },
  );

  Future<({SaveSync sync, SaveReview review})> _prepare(
    SaveLocations input, {
    String? acceptedDigest,
    String? installation,
  }) async {
    await server.verifyStorage?.call();
    final directory = installation ?? (await executable()).parent.path;
    final winePrefix = Platform.isLinux ? prefix : null;
    final windowsProfile = Platform.isWindows && server.trustedMount != null
        ? p.join(prefix, 'profile')
        : null;
    if (input.path.isEmpty != input.title.isEmpty) {
      throw SaveLocationError.manifest;
    }
    if (input.registry.isNotEmpty &&
        (!supportsRegistry || input.path.isEmpty)) {
      throw SaveLocationError.registry;
    }
    LudusaviRules? rules;
    var digest = '';
    if (input.path.isNotEmpty) {
      final bytes = await _readManifest(input.path, server.trustedMount);
      digest = sha256.convert(bytes).toString();
      if (acceptedDigest != null && acceptedDigest != digest) {
        throw SaveLocationError.changed;
      }
      try {
        rules = ludusaviRules(
          utf8.decode(bytes),
          input.title,
          directory,
          prefix: winePrefix,
          windowsProfile: windowsProfile,
          registryValues: input.approvedValues,
          allowWindowsProfile: !server.runtime.private || winePrefix != null,
        );
      } on Object {
        throw input.registry.isEmpty
            ? SaveLocationError.manifest
            : SaveLocationError.registry;
      }
    }
    final sync = SaveSync(
      server.client,
      id,
      directory,
      trustedMount: server.trustedMount,
      verifyStorage: server.verifyStorage,
      verifyCleanup: server.verifyCleanup,
      stateDirectory: _syncDirectory(server, id),
      prefix: winePrefix,
      windowsProfile: windowsProfile,
      title: (winePrefix != null || windowsProfile != null) && rules == null
          ? novel.title
          : null,
      extraDirectories: input.extraDirectories,
      // The installer applies each release's receipt itself while migrating
      // saves. For all other operations use the active build's receipt.
      packagedFiles: installation == null
          ? await server.installer.packagedFiles(id)
          : const {},
      rules: rules,
    );
    return (
      sync: sync,
      review: SaveReview._(input, digest, rules?.filePatterns ?? const []),
    );
  }

  Future<void> play() => server.exclusive(id, () async {
    final file = await executable();
    final sync = server.online && prefs.sync ? await saves() : null;
    if (sync == null) {
      await _checkRecovery(server, id, file.parent.path);
    } else {
      await sync.beforeLaunch();
    }
    if (server.closed || server.runtime.locked) return;
    final process = await server.runtime.launch(
      directory: file.parent,
      executable: p.basename(file.path),
      prefix: Directory(prefix),
      profile: LaunchProfile(
        wine: prefs.wine,
        japanese: prefs.japanese,
        dxvk: prefs.dxvk,
        gamescope: prefs.gamescope,
        protonPath: prefs.protonPath.isEmpty ? null : prefs.protonPath,
      ),
    );
    await process.exitCode;
    if (!server.closed && !server.runtime.locked) await sync?.afterExit();
  });

  Future<List<StreamHost>> hosts() => StreamHost.list(server);
  Future<Fields> control(
    String host,
    String action, {
    String? generation,
  }) async {
    if (action != 'start' && (generation == null || generation.isEmpty)) {
      throw StateError('Refresh the host session');
    }
    final operation =
        prefs.webRtc && const {'start', 'resume', 'takeover'}.contains(action)
        ? '$action:webrtc'
        : action;
    final payload = jsonDecode(
      await server.controlClient.play.control(
        host,
        id,
        action == 'start' ? operation : '$operation:$generation',
      ),
    );
    return payload as Fields;
  }
}
