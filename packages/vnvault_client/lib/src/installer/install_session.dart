import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'build_manifest.dart';
import 'embedded_saves.dart';
import 'install_storage.dart';
import 'part_downloader.dart';

typedef DownloadProgress = void Function(int received, int total);

class InstallCancelled implements Exception {
  const InstallCancelled();
}

/// Short-lived context for one exclusive build installation or repair.
///
/// Owns the per-job HTTP client, cancellation polling timer and cumulative
/// progress state shared across part staging and [PartDownloader].
final class InstallSession {
  InstallSession({
    required this.gameStorage,
    required this.manifest,
    required this.downloader,
    this.onProgress,
    bool Function()? cancelled,
  }) : _cancelled = cancelled,
       client = HttpClient()
         ..autoUncompress = false
         ..connectionTimeout = const Duration(seconds: 15) {
    // A stalled socket produces no chunks to run the cancellation check.
    // Closing this job's client interrupts both header and body waits.
    _poll = cancelled == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 250), (timer) {
            if (cancelled()) {
              _aborted = true;
              timer.cancel();
              client.close(force: true);
            }
          });
  }

  final GameStorage gameStorage;
  final BuildManifest manifest;
  final PartDownloader downloader;
  final DownloadProgress? onProgress;
  final bool Function()? _cancelled;
  final HttpClient client;

  Timer? _poll;
  var _aborted = false;
  var _completedBytes = 0;

  InstallStorage get storage => gameStorage.storage;
  Directory get game => gameStorage.game;
  String get version => manifest.version;

  void checkCancelled() {
    if (_aborted || (_cancelled?.call() ?? false)) {
      throw const InstallCancelled();
    }
  }

  void reportPartProgress(int received) =>
      onProgress?.call(_completedBytes + received, manifest.total);

  void finishPart(BuildPart part) {
    _completedBytes += part.size;
    onProgress?.call(_completedBytes, manifest.total);
  }

  void dispose() {
    _poll?.cancel();
    client.close(force: true);
  }

  Future<File> run(
    String rawManifest, {
    required InstalledRevision? prior,
    required bool isRepair,
    ExtraSaveFiles? extraSaveFiles,
  }) async {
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

    final File exe;
    final InstalledRevision? previous;
    try {
      onProgress?.call(0, manifest.total);
      for (var i = 0; i < manifest.files.length; i++) {
        await _stagePart(i, manifest.files[i], pending, stage, prior);
      }
      checkCancelled();
      await storage.paths.verify();
      final receipt = gameStorage.receiptFileFor(release);
      await storage.guardPath(stage, receipt.path);
      await receipt.writeAsString(rawManifest, flush: true);
      if (prior != null) {
        await carrySaves(
          gameStorage,
          prior,
          release,
          manifest,
          extraSaveFiles,
          check: checkCancelled,
        );
      }
      checkCancelled();
      await gameStorage.guard(pending.path);
      previous = isRepair
          ? await gameStorage.readRevision(previous: true)
          : prior;
      exe = await gameStorage.activate(release, previous);
    } catch (_) {
      await storage.paths.verifyForCleanup();
      await gameStorage.guard(stage.path);
      await stage.delete(recursive: true);
      checkCancelled();
      rethrow;
    } finally {
      dispose();
    }
    // Cleanup can fail after activation. Never remove the live release.
    await gameStorage.pruneStale({
      release.folder,
      if (previous != null) previous.folder,
    });
    return exe;
  }

  Future<void> _stagePart(
    int index,
    BuildPart part,
    Directory pending,
    Directory stage,
    InstalledRevision? prior,
  ) async {
    checkCancelled();
    final segments = part.name.split('/');
    final dest = File(path.joinAll([stage.path, ...segments]));
    await storage.guardPath(stage, dest.path, createParents: true);
    final cache = File(path.join(pending.path, '$index'));
    await storage.guardPath(pending, cache.path);
    if (prior != null) {
      final local = File(path.joinAll([game.path, prior.folder, ...segments]));
      if (await gameStorage.guard(local.path, reuse: true) &&
          await isVerifiedPart(local, part, checkCancelled)) {
        await storage.copyFile(local, dest, checkCancelled);
      }
    }
    if (!await dest.exists()) {
      if (!await isVerifiedPart(cache, part, checkCancelled)) {
        await downloader.fetch(this, index, part, cache);
      }
      await storage.copyFile(cache, dest, checkCancelled);
    }
    if (!await isVerifiedPart(dest, part, checkCancelled)) {
      throw const FormatException('Staged file failed verification');
    }
    finishPart(part);
  }
}
