import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'src/installer/build_manifest.dart';
import 'src/installer/embedded_saves.dart';
import 'src/installer/install_storage.dart';
import 'src/installer/part_downloader.dart';
import 'src/save_recovery.dart';
import 'src/storage_paths.dart';

export 'src/installer/embedded_saves.dart' show ExtraSaveFiles;
export 'src/save_recovery.dart' show SaveRecoveryRequired;

typedef DownloadProgress = void Function(int received, int total);

class InstallCancelled implements Exception {
  const InstallCancelled();
}

/// Use a separate [root] per library server. No network access is required to
/// resolve installed releases or roll back. Do not update a running game.
class GameInstaller {
  /// Supply [trustedMount] only for an existing, verified volume. Its target
  /// is lazily pinned on first async check and the profile under it must
  /// already exist.
  GameInstaller({
    required Directory root,
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    required this.webBase,
    required this.authorization,
  }) : root = root.absolute,
       _storage = InstallStorage(
         root.absolute,
         StoragePaths(
           trustedMount,
           verifyStorage: verifyStorage,
           verifyCleanup: verifyCleanup,
         ),
       ) {
    _downloader = PartDownloader(
      storage: _storage,
      webBase: webBase,
      authorization: authorization,
    );
  }

  final Directory root;
  final InstallStorage _storage;
  late final PartDownloader _downloader;
  final Uri webBase;
  final Future<String?> Function() authorization;

  static String buildId(String raw) => BuildManifest.parse(raw).version;

  Future<String?> currentBuild(int id) async =>
      (await _storage.forGame(id).readRevision())?.version;

  /// Shipped files reserved by the active build. Save locations are relative
  /// to the executable, which is always at the release root.
  Future<Set<String>> packagedFiles(int id) async {
    final gameStorage = _storage.forGame(id);
    final current = await gameStorage.readRevision();
    if (current == null) throw StateError('Install missing');
    final receipt = await gameStorage.readReceipt(current);
    return {for (final file in receipt.files) file.name};
  }

  Future<File?> executable(int id) async {
    final gameStorage = _storage.forGame(id);
    final current = await gameStorage.readRevision();
    if (current == null) return null;
    final file = File(
      path.join(gameStorage.game.path, current.folder, current.executable),
    );
    await gameStorage.guard(file.path);
    if (!await file.exists()) return null;
    return file;
  }

  Future<File> rollback(int id, {ExtraSaveFiles? extraSaveFiles}) {
    final gameStorage = _storage.forGame(id);
    return gameStorage.exclusive(() async {
      final current = await gameStorage.readRevision();
      final old = await gameStorage.readRevision(previous: true);
      if (current == null || old == null) {
        throw StateError('Nothing to roll back');
      }
      final manifest = await gameStorage.readReceipt(old);
      if (!await gameStorage.isIntact(old, manifest, () {})) {
        throw const FormatException('Previous build failed verification');
      }
      final rollback = InstallRollback();
      try {
        await carrySaves(
          gameStorage,
          current,
          old,
          manifest,
          extraSaveFiles,
          rollback: rollback,
        );
        return await gameStorage.activate(old, current);
      } catch (_) {
        if (!await rollback.files.undo(_storage.paths)) {
          throw const SaveRecoveryRequired();
        }
        if (rollback.backup case final Directory backup) {
          await gameStorage.guard(backup.path);
          if (await backup
              .list(recursive: true, followLinks: false)
              .any((entry) => entry is! Directory)) {
            throw const SaveRecoveryRequired();
          }
          await backup.delete(recursive: true);
        }
        rethrow;
      }
    });
  }

  /// Bind remote responses to the queued job before touching any game files.
  Future<File> install(
    String raw, {
    int? expectedId,
    String? expectedPatch,
    ExtraSaveFiles? extraSaveFiles,
    DownloadProgress? onProgress,
    bool Function()? cancelled,
  }) async {
    final manifest = BuildManifest.parse(raw);
    if (expectedId != null && expectedId != manifest.id ||
        expectedPatch != null && expectedPatch != manifest.patch) {
      throw const FormatException('Unexpected game or patch');
    }
    final gameStorage = _storage.forGame(manifest.id);
    final game = gameStorage.game;
    return gameStorage.exclusive(() async {
      var aborted = false;
      void check() {
        if (aborted || (cancelled?.call() ?? false)) {
          throw const InstallCancelled();
        }
      }

      check();
      final prior = await gameStorage.readRevision();
      final isRepair = prior?.version == manifest.version;
      if (prior != null &&
          isRepair &&
          await gameStorage.isIntact(prior, manifest, check) &&
          await gameStorage.receiptMatches(prior, raw)) {
        check();
        onProgress?.call(manifest.total, manifest.total);
        return File(path.join(game.path, prior.folder, prior.executable));
      }
      final pending = Directory(
        path.join(game.path, 'pending-${manifest.version}'),
      );
      await gameStorage.guard(pending.path);
      await pending.create();
      await gameStorage.guard(pending.path);
      final stage = await game.createTemp('release-');
      final release = InstalledRevision(
        path.basename(stage.path),
        manifest.version,
        manifest.executable,
      );
      final client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 15);
      // A stalled socket produces no chunks to run the cancellation check.
      // Closing this job's client interrupts both header and body waits.
      final poll = cancelled == null
          ? null
          : Timer.periodic(const Duration(milliseconds: 250), (timer) {
              if (cancelled()) {
                aborted = true;
                timer.cancel();
                client.close(force: true);
              }
            });
      var done = 0;

      final File exe;
      final InstalledRevision? previous;
      try {
        onProgress?.call(0, manifest.total);
        for (var i = 0; i < manifest.files.length; i++) {
          check();
          final part = manifest.files[i];
          final segments = part.name.split('/');
          final dest = File(path.joinAll([stage.path, ...segments]));
          await _storage.guardPath(stage, dest.path, createParents: true);
          final cache = File(path.join(pending.path, '$i'));
          await _storage.guardPath(pending, cache.path);
          if (prior != null) {
            final local = File(
              path.joinAll([game.path, prior.folder, ...segments]),
            );
            if (await gameStorage.guard(local.path, reuse: true) &&
                await isVerifiedPart(local, part, check)) {
              await _storage.copyFile(local, dest, check);
            }
          }
          if (!await dest.exists()) {
            if (!await isVerifiedPart(cache, part, check)) {
              await _downloader.fetch(
                client,
                manifest.version,
                i,
                part,
                cache,
                check,
                (n) => onProgress?.call(done + n, manifest.total),
              );
            }
            await _storage.copyFile(cache, dest, check);
          }
          if (!await isVerifiedPart(dest, part, check)) {
            throw const FormatException('Staged file failed verification');
          }
          done += part.size;
          onProgress?.call(done, manifest.total);
        }
        check();
        await _storage.paths.verify();
        final receipt = gameStorage.receiptFileFor(release);
        await _storage.guardPath(stage, receipt.path);
        await receipt.writeAsString(raw, flush: true);
        if (prior != null) {
          await carrySaves(
            gameStorage,
            prior,
            release,
            manifest,
            extraSaveFiles,
            check: check,
          );
        }
        check();
        await gameStorage.guard(pending.path);
        previous = isRepair
            ? await gameStorage.readRevision(previous: true)
            : prior;
        exe = await gameStorage.activate(release, previous);
      } catch (_) {
        await _storage.paths.verifyForCleanup();
        await gameStorage.guard(stage.path);
        await stage.delete(recursive: true);
        check();
        rethrow;
      } finally {
        poll?.cancel();
        client.close(force: true);
      }
      // Cleanup can fail after activation. Never remove the live release.
      await gameStorage.pruneStale({
        release.folder,
        if (previous != null) previous.folder,
      });
      return exe;
    });
  }
}
