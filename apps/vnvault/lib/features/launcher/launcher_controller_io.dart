import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/windows_registry.dart';

import '../../core/preferences.dart';
import '../../core/stores.dart';
import '../connections/connection_controller.dart';
import '../library/library_controller.dart';
import '../library/library_model.dart';
import '../settings/settings_controller.dart';
import 'runtime.dart';
import 'save_locations.dart';

export 'save_locations.dart' show SaveLocationError, SaveLocations, SaveReview;

part 'launcher_controller_io.g.dart';

@Riverpod(keepAlive: true)
SaveMappingStore saveMappingStore(Ref ref) =>
    throw StateError('No server selected');

sealed class SaveChoice {
  const SaveChoice();
}

final class KeepLocalSave extends SaveChoice {
  const KeepLocalSave();
}

final class RestoreSave extends SaveChoice {
  const RestoreSave(this.snapshotId);
  final String snapshotId;
}

@Riverpod(keepAlive: true)
class LauncherController extends _$LauncherController {
  @override
  void build() {
    ref.watch(connectionProvider);
    ref.watch(gameRuntimeProvider);
    ref.watch(saveMappingStoreProvider);
  }

  Launcher _launcher(Novel novel) => Launcher(
    ref.read(connectionProvider),
    ref.read(gameRuntimeProvider),
    ref.read(saveMappingStoreProvider),
    novel,
    ref.read(settingsProvider),
  );

  bool get supportsRegistry =>
      Platform.isWindows && !ref.read(gameRuntimeProvider).private;

  Future<List<String>> patches(int id) =>
      ref.read(connectionProvider).client.build.patches(id);

  Future<void> rollback(Novel novel) async {
    final server = ref.read(connectionProvider);
    final runtime = ref.read(gameRuntimeProvider);
    final store = ref.read(saveMappingStoreProvider);
    await server.exclusive(
      novel.id,
      () => server.installer.rollback(
        novel.id,
        extraSaveFiles: (release, executable) => Launcher.extraSaveFiles(
          server,
          runtime,
          store,
          novel.id,
          release,
          executable,
        ),
      ),
    );
    if (ref.mounted) {
      await ref.read(libraryProvider.notifier).refresh(local: true);
    }
  }

  Future<List<SaveSnapshot>> saveHistory(Novel novel) {
    final launcher = _launcher(novel);
    return launcher.server.exclusive(
      novel.id,
      () async => (await launcher.saves()).history(),
    );
  }

  Future<void> applySaveChoice(
    Novel novel,
    SaveChoice choice,
    List<SaveSnapshot> reviewedHistory,
  ) {
    final launcher = _launcher(novel);
    return launcher.server.exclusive(novel.id, () async {
      final sync = await launcher.saves();
      switch (choice) {
        case KeepLocalSave():
          await sync.keepLocal(reviewedHistory: reviewedHistory);
        case RestoreSave(:final snapshotId):
          await sync.restore(snapshotId, reviewedHistory: reviewedHistory);
      }
    });
  }

  Future<({SaveLocations locations, String digest})> savedLocations(
    Novel novel,
  ) => _launcher(novel).savedLocations();

  Future<SaveReview> reviewLocations(Novel novel, SaveLocations input) =>
      _launcher(novel).reviewLocations(input);

  Future<void> saveLocations(Novel novel, SaveReview review) =>
      _launcher(novel).saveLocations(review);

  Future<void> play(Novel novel) => _launcher(novel).play();
}

class Launcher {
  Launcher(this.server, this.runtime, this.store, this.novel, this.prefs);

  final LibraryConnection server;
  final GameRuntime runtime;
  final SaveMappingStore store;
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

  bool get supportsRegistry => Platform.isWindows && !runtime.private;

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
    config: SaveSyncConfig(
      stateDirectory: _syncDirectory(server, id),
      trustedMount: server.trustedMount,
      verifyStorage: server.verifyStorage,
    ),
  ).checkRecovery();

  /// Re-evaluate the approved paths relative to each build's executable.
  /// Installation and rollback already hold the game's exclusive lock.
  static Future<List<String>> extraSaveFiles(
    LibraryConnection server,
    GameRuntime runtime,
    SaveMappingStore store,
    int id,
    Directory release,
    String executable,
  ) async {
    await _checkRecovery(server, id, release.path);
    final title = await store.titleEntry(id);
    if (title == null) return const [];
    final launcher = Launcher(
      server,
      runtime,
      store,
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
        final stored = await store.loadMapping(id, novel.folder);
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
      if (server.closed || runtime.locked) {
        throw StateError('Connection unavailable');
      }
      await store.setMapping(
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
      final bytes = await readSaveManifest(input.path, server.trustedMount);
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
          registryStore: supportsRegistry && input.approvedValues.isNotEmpty
              ? WindowsSaveRegistry()
              : null,
          allowWindowsProfile: !runtime.private || winePrefix != null,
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
      config: SaveSyncConfig(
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
      ),
    );
    return (
      sync: sync,
      review: SaveReview(input, digest, rules?.filePatterns ?? const []),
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
    if (server.closed || runtime.locked) return;
    final process = await runtime.launch(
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
    if (!server.closed && !runtime.locked) await sync?.afterExit();
  });
}
