import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'save_recovery.dart';
import 'src/installer/build_manifest.dart';
import 'src/installer/embedded_saves.dart';
import 'src/storage_paths.dart';

export 'save_recovery.dart' show SaveRecoveryRequired;
export 'src/installer/embedded_saves.dart' show ExtraSaveFiles;

typedef DownloadProgress = void Function(int received, int total);

class InstallCancelled implements Exception {
  const InstallCancelled();
}

/// Use a separate [root] per library server. No network access is required to
/// resolve installed releases or roll back. Do not update a running game.
class GameInstaller {
  /// Supply [trustedMount] only for an existing, verified volume. Its target
  /// is pinned for this installer and the profile under it must already exist.
  GameInstaller({
    required Directory root,
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    required this.webBase,
    required this.authorization,
  }) : root = root.absolute,
       _paths = StoragePaths(
         trustedMount,
         verifyStorage: verifyStorage,
         verifyCleanup: verifyCleanup,
       );

  final Directory root;
  final StoragePaths _paths;
  final Uri webBase;
  final Future<String?> Function() authorization;
  static final _busy = <String>{};

  static String buildId(String raw) => BuildManifest.parse(raw).version;

  Directory _game(int id) {
    if (id <= 0) throw ArgumentError.value(id);
    return Directory(path.join(root.path, '$id'));
  }

  Future<InstalledRevision?> _read(
    Directory game, {
    bool previous = false,
  }) async {
    await _paths.verify();
    final file = File(path.join(game.path, 'state.json'));
    await guardInstallPath(root, _paths, game, file.path);
    if (!await file.exists()) return null;
    if (await file.length() > 8192) {
      throw const FormatException('Invalid install record');
    }
    final state = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final value = state[previous ? 'previous' : 'current'];
    if (value == null) return null;
    return InstalledRevision.parse(value);
  }

  Future<String?> currentBuild(int id) async =>
      (await _read(_game(id)))?.version;

  /// Shipped files reserved by the active build. Save locations are relative
  /// to the executable, which is always at the release root.
  Future<Set<String>> packagedFiles(int id) async {
    final game = _game(id);
    final current = await _read(game);
    if (current == null) throw StateError('Install missing');
    final receipt = await readInstallReceipt(root, _paths, game, current, id);
    return {for (final file in receipt.files) file.name};
  }

  Future<File?> executable(int id) async {
    final game = _game(id);
    final current = await _read(game);
    if (current == null) return null;
    final file = File(path.join(game.path, current.folder, current.executable));
    await guardInstallPath(root, _paths, game, file.path);
    if (!await file.exists()) return null;
    return file;
  }

  Future<File> _exclusive(
    int id,
    Future<File> Function(Directory game) body,
  ) async {
    final game = _game(id);
    if (!_busy.add(game.path)) throw StateError('Install already active');
    try {
      await _paths.verify();
      await guardInstallPath(
        root,
        _paths,
        root,
        game.path,
        createParents: true,
      );
      await guardInstallPath(root, _paths, root, game.path);
      await game.create();
      final lock = File(path.join(game.path, 'install.lock'));
      await guardInstallPath(root, _paths, game, lock.path);
      final handle = await lock.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        return await body(game);
      } finally {
        await handle.close();
      }
    } finally {
      _busy.remove(game.path);
    }
  }

  Future<File> _activate(
    Directory game,
    InstalledRevision next,
    InstalledRevision? prior,
  ) async {
    final exe = File(path.join(game.path, next.folder, next.executable));
    await _paths.verify();
    await guardInstallPath(root, _paths, game, exe.path);
    if (!await exe.exists()) throw StateError('Missing executable');
    final pointer = File(path.join(game.path, 'next.json'));
    await guardInstallPath(root, _paths, game, pointer.path);
    if (await pointer.exists()) await pointer.delete();
    try {
      await pointer.writeAsString(
        jsonEncode({'current': next, 'previous': prior}),
        flush: true,
      );
      await _paths.verify();
      await guardInstallPath(
        root,
        _paths,
        game,
        path.join(game.path, 'state.json'),
      );
      await pointer.rename(path.join(game.path, 'state.json'));
    } catch (_) {
      await _paths.verifyForCleanup();
      await guardInstallPath(root, _paths, game, pointer.path);
      if (await pointer.exists()) await pointer.delete();
      rethrow;
    }
    return exe;
  }

  Future<File> rollback(int id, {ExtraSaveFiles? extraSaveFiles}) =>
      _exclusive(id, (game) async {
        final current = await _read(game);
        final old = await _read(game, previous: true);
        if (current == null || old == null) {
          throw StateError('Nothing to roll back');
        }
        final manifest = await readInstallReceipt(root, _paths, game, old, id);
        if (!await _intact(game, old, manifest, () {})) {
          throw const FormatException('Previous build failed verification');
        }
        final rollback = InstallRollback();
        try {
          await carrySaves(
            root,
            _paths,
            game,
            current,
            old,
            manifest,
            extraSaveFiles,
            rollback: rollback,
          );
          return await _activate(game, old, current);
        } catch (_) {
          if (!await rollback.files.undo(_paths)) {
            throw const SaveRecoveryRequired();
          }
          if (rollback.backup case final Directory backup) {
            await guardInstallPath(root, _paths, game, backup.path);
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

  Future<bool> _intact(
    Directory game,
    InstalledRevision revision,
    BuildManifest manifest,
    void Function() check,
  ) async {
    if (revision.version != manifest.version ||
        revision.executable != manifest.executable) {
      return false;
    }
    for (final part in manifest.files) {
      check();
      final file = File(
        path.joinAll([game.path, revision.folder, ...part.name.split('/')]),
      );
      if (!await guardInstallPath(root, _paths, game, file.path, reuse: true) ||
          !await isVerifiedPart(file, part, check)) {
        return false;
      }
    }
    return true;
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
    return _exclusive(manifest.id, (game) async {
      var aborted = false;
      void check() {
        if (aborted || (cancelled?.call() ?? false)) {
          throw const InstallCancelled();
        }
      }

      check();
      final prior = await _read(game);
      final isRepair = prior?.version == manifest.version;
      if (prior != null &&
          isRepair &&
          await _intact(game, prior, manifest, check) &&
          await _receiptMatches(game, prior, raw)) {
        check();
        onProgress?.call(manifest.total, manifest.total);
        return File(path.join(game.path, prior.folder, prior.executable));
      }
      final pending = Directory(
        path.join(game.path, 'pending-${manifest.version}'),
      );
      await guardInstallPath(root, _paths, game, pending.path);
      await pending.create();
      await guardInstallPath(root, _paths, game, pending.path);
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
      try {
        onProgress?.call(0, manifest.total);
        for (var i = 0; i < manifest.files.length; i++) {
          check();
          final part = manifest.files[i];
          final segments = part.name.split('/');
          final dest = File(path.joinAll([stage.path, ...segments]));
          await guardInstallPath(
            root,
            _paths,
            stage,
            dest.path,
            createParents: true,
          );
          final cache = File(path.join(pending.path, '$i'));
          await guardInstallPath(root, _paths, pending, cache.path);
          if (prior != null) {
            final local = File(
              path.joinAll([game.path, prior.folder, ...segments]),
            );
            if (await guardInstallPath(
                  root,
                  _paths,
                  game,
                  local.path,
                  reuse: true,
                ) &&
                await isVerifiedPart(local, part, check)) {
              await copyInstallFile(root, _paths, local, dest, check);
            }
          }
          if (!await dest.exists()) {
            if (!await isVerifiedPart(cache, part, check)) {
              await _fetch(
                client,
                manifest.version,
                i,
                part,
                cache,
                check,
                (n) => onProgress?.call(done + n, manifest.total),
              );
            }
            await copyInstallFile(root, _paths, cache, dest, check);
          }
          if (!await isVerifiedPart(dest, part, check)) {
            throw const FormatException('Staged file failed verification');
          }
          done += part.size;
          onProgress?.call(done, manifest.total);
        }
        check();
        await _paths.verify();
        final receipt = receiptFileFor(game, release);
        await guardInstallPath(root, _paths, stage, receipt.path);
        await receipt.writeAsString(raw, flush: true);
        if (prior != null) {
          await carrySaves(
            root,
            _paths,
            game,
            prior,
            release,
            manifest,
            extraSaveFiles,
            check: check,
          );
        }
        check();
        await guardInstallPath(root, _paths, game, pending.path);
        exe = await _activate(
          game,
          release,
          isRepair ? await _read(game, previous: true) : prior,
        );
      } catch (_) {
        await _paths.verifyForCleanup();
        await guardInstallPath(root, _paths, game, stage.path);
        await stage.delete(recursive: true);
        check();
        rethrow;
      } finally {
        poll?.cancel();
        client.close(force: true);
      }
      // Cleanup can fail after activation. Never remove the live release.
      await _paths.verifyForCleanup();
      await guardInstallPath(root, _paths, game, pending.path);
      try {
        await pending.delete(recursive: true);
      } on FileSystemException {
        // A later repair can reuse partial data.
      }
      return exe;
    });
  }

  Future<bool> _receiptMatches(
    Directory game,
    InstalledRevision prior,
    String raw,
  ) async {
    final file = receiptFileFor(game, prior);
    await guardInstallPath(root, _paths, game, file.path);
    if (!await file.exists() || await file.length() > 32 * 1024 * 1024) {
      return false;
    }
    try {
      return await file.readAsString() == raw;
    } on FormatException {
      return false;
    }
  }

  Future<void> _fetch(
    HttpClient client,
    String version,
    int index,
    BuildPart part,
    File cache,
    void Function() check,
    void Function(int) progress,
  ) async {
    if (webBase.host.isEmpty ||
        webBase.hasFragment ||
        webBase.hasQuery ||
        webBase.userInfo.isNotEmpty ||
        !(webBase.scheme == 'https' ||
            webBase.scheme == 'http' &&
                const {
                  '127.0.0.1',
                  '::1',
                  'localhost',
                }.contains(webBase.host))) {
      throw const FormatException('A secure web origin is required');
    }
    final url = webBase.replace(
      pathSegments: [
        ...webBase.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'v1',
        'files',
        version,
        '$index',
      ],
    );
    if (part.size == 0) {
      if (await cache.exists()) await cache.delete();
      await cache.create(exclusive: true);
      return;
    }
    var retries = 0;
    while (true) {
      check();
      await guardInstallPath(root, _paths, cache.parent, cache.path);
      var start = await cache.exists() ? await cache.length() : 0;
      if (start >= part.size) {
        await cache.delete();
        start = 0;
      }
      final credential = await authorization();
      if (credential == null || credential.isEmpty) {
        throw StateError('Credentials required');
      }
      await guardInstallPath(root, _paths, cache.parent, cache.path);
      final request = await client.getUrl(url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, credential);
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.ifMatchHeader, '"${part.hash}"');
      if (start > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode == 429 && retries++ < 2) {
        final seconds = int.tryParse(
          response.headers.value(HttpHeaders.retryAfterHeader) ?? '',
        );
        if (seconds == null || seconds < 0 || seconds > 60) {
          throw const HttpException('Download throttled');
        }
        await response.timeout(const Duration(seconds: 30)).drain<void>();
        for (var i = 0; i < seconds; i++) {
          check();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        continue;
      }
      if (response.statusCode == 200) {
        start = 0;
      } else if (response.statusCode != 206 ||
          response.headers.value(HttpHeaders.contentRangeHeader) !=
              'bytes $start-${part.size - 1}/${part.size}') {
        throw HttpException('Download refused (${response.statusCode})');
      }
      if (response.contentLength >= 0 &&
          response.contentLength != part.size - start) {
        throw const HttpException('Incorrect response size');
      }
      var received = start;
      await _paths.verify();
      await guardInstallPath(root, _paths, cache.parent, cache.path);
      final sink = cache.openWrite(
        mode: start == 0 ? FileMode.write : FileMode.append,
      );
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 30)).map((chunk) {
            check();
            if (chunk.length > part.size - received) {
              throw const HttpException('Exceeded file size');
            }
            received += chunk.length;
            progress(received);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (received != part.size) throw const HttpException('Incomplete file');
      await guardInstallPath(root, _paths, cache.parent, cache.path);
      if (await isVerifiedPart(cache, part, check)) return;
      await cache.delete();
      if (start == 0) break;
    }
    throw const FormatException('Download failed verification');
  }
}
