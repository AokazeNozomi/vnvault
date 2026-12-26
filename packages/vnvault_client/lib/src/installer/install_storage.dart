import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../save_paths.dart';
import '../storage_paths.dart';
import 'build_manifest.dart';

class InstallRollback {
  final files = SaveFileChanges();
  Directory? backup;
}

Stream<List<int>> readCheckedFile(File file, void Function() check) =>
    file.openRead().map((chunk) {
      check();
      return chunk;
    });

Future<bool> isVerifiedPart(
  File file,
  BuildPart part,
  void Function() check,
) async {
  if (!await file.exists() || await file.length() != part.size) return false;
  return (await sha256.bind(readCheckedFile(file, check)).single).toString() ==
      part.hash;
}

/// Manages guarded filesystem access under a single installer root.
final class InstallStorage {
  const InstallStorage(this.root, this.paths);

  final Directory root;
  final StoragePaths paths;
  static final _busy = <String>{};

  GameStorage forGame(int id) {
    if (id <= 0) throw ArgumentError.value(id);
    return GameStorage(this, Directory(path.join(root.path, '$id')), id);
  }

  Future<bool> guardPath(
    Directory base,
    String target, {
    bool reuse = false,
    bool createParents = false,
  }) async {
    if (!paths.contains(root.path) ||
        !path.isWithin(root.path, target) ||
        !path.isWithin(base.path, target)) {
      throw const FormatException('Unsafe install path');
    }
    return paths.check(
      target,
      reuseBelow: reuse ? base.path : null,
      createParents: createParents,
    );
  }

  Future<void> copyFile(File file, File target, void Function() check) async {
    await guardPath(file.parent, file.path);
    await guardPath(target.parent, target.path);
    final output = target.openWrite();
    try {
      await output.addStream(readCheckedFile(file, check));
    } finally {
      await output.close();
    }
  }
}

/// Manages revision state, receipts, locking and cleanup for one game directory.
final class GameStorage {
  const GameStorage(this.storage, this.game, this.id);

  final InstallStorage storage;
  final Directory game;
  final int id;

  StoragePaths get paths => storage.paths;

  Future<bool> guard(
    String target, {
    bool reuse = false,
    bool createParents = false,
  }) => storage.guardPath(
    game,
    target,
    reuse: reuse,
    createParents: createParents,
  );

  Future<InstalledRevision?> readRevision({bool previous = false}) async {
    await paths.verify();
    final file = File(path.join(game.path, 'state.json'));
    await guard(file.path);
    if (!await file.exists()) return null;
    if (await file.length() > 8192) {
      throw const FormatException('Invalid install record');
    }
    final state = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final value = state[previous ? 'previous' : 'current'];
    if (value == null) return null;
    return InstalledRevision.parse(value);
  }

  File receiptFileFor(InstalledRevision revision) =>
      File(path.join(game.path, revision.folder, '.vnvault-manifest.json'));

  Future<BuildManifest> readReceipt(InstalledRevision revision) async {
    final receipt = receiptFileFor(revision);
    await guard(receipt.path);
    if (await receipt.length() > 32 * 1024 * 1024) {
      throw const FormatException('Invalid install receipt');
    }
    final manifest = BuildManifest.parse(await receipt.readAsString());
    if (manifest.id != id ||
        revision.version != manifest.version ||
        revision.executable != manifest.executable) {
      throw const FormatException('Receipt does not match installation');
    }
    return manifest;
  }

  Future<bool> receiptMatches(InstalledRevision prior, String raw) async {
    final file = receiptFileFor(prior);
    await guard(file.path);
    if (!await file.exists() || await file.length() > 32 * 1024 * 1024) {
      return false;
    }
    try {
      return await file.readAsString() == raw;
    } on FormatException {
      return false;
    }
  }

  Future<bool> isIntact(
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
      if (!await guard(file.path, reuse: true) ||
          !await isVerifiedPart(file, part, check)) {
        return false;
      }
    }
    return true;
  }

  Future<File> exclusive(Future<File> Function() body) async {
    final key = path.canonicalize(game.path);
    if (!InstallStorage._busy.add(key)) {
      throw StateError('Install already active');
    }
    try {
      await paths.verify();
      await storage.guardPath(storage.root, game.path, createParents: true);
      await storage.guardPath(storage.root, game.path);
      await game.create();
      final lock = File(path.join(game.path, 'install.lock'));
      await guard(lock.path);
      final handle = await lock.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        return await body();
      } finally {
        await handle.close();
      }
    } finally {
      InstallStorage._busy.remove(key);
    }
  }

  Future<File> activate(
    InstalledRevision next,
    InstalledRevision? prior,
  ) async {
    final exe = File(path.join(game.path, next.folder, next.executable));
    await paths.verify();
    await guard(exe.path);
    if (!await exe.exists()) throw StateError('Missing executable');
    final pointer = File(path.join(game.path, 'next.json'));
    await guard(pointer.path);
    if (await pointer.exists()) await pointer.delete();
    try {
      await pointer.writeAsString(
        jsonEncode({'current': next, 'previous': prior}),
        flush: true,
      );
      await paths.verify();
      await guard(path.join(game.path, 'state.json'));
      await pointer.rename(path.join(game.path, 'state.json'));
    } catch (_) {
      await paths.verifyForCleanup();
      await guard(pointer.path);
      if (await pointer.exists()) await pointer.delete();
      rethrow;
    }
    return exe;
  }

  /// Removes unreferenced `release-*` and stale `pending-*` directories after
  /// activation while preserving `prior-saves-*` and `restore-*` backups.
  Future<void> pruneStale(Set<String> keepFolders) async {
    await paths.verifyForCleanup();
    final entries = await game.list(followLinks: false).toList();
    for (final entry in entries) {
      if (entry is! Directory) continue;
      final name = path.basename(entry.path);
      final isStaleRelease =
          name.startsWith('release-') && !keepFolders.contains(name);
      final isPending = name.startsWith('pending-');
      if (!isStaleRelease && !isPending) continue;
      try {
        await guard(entry.path);
        if (await FileSystemEntity.type(entry.path, followLinks: false) ==
            FileSystemEntityType.directory) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        // Post-activation cleanup must never fail a live release.
      } on FormatException {
        // Skip unexpected entries without disturbing the activated release.
      }
    }
  }
}
