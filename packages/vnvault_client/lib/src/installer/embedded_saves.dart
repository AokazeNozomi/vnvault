import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../../save_recovery.dart';
import '../save_paths.dart';
import '../storage_paths.dart';
import 'build_manifest.dart';

/// Existing game-relative files selected by a trusted local save profile.
/// Return forward-slash paths only. Packaged assets are never migrated.
typedef ExtraSaveFiles = Future<List<String>> Function(
  Directory release,
  String executable,
);

String _saveKey(String name) => Platform.isWindows ? name.toLowerCase() : name;

Future<Map<String, File>> embeddedSaves(
  Directory root,
  StoragePaths paths,
  Directory release,
  void Function() check,
  Set<String> extra,
) async {
  await guardInstallPath(root, paths, release.parent, release.path);
  final files = <String, File>{};
  await for (final item in release.list(recursive: true, followLinks: false)) {
    check();
    if (item is Directory) continue;
    if (item is File && isSaveStagingFile(path.basename(item.path))) continue;
    final name = path.relative(item.path, from: release.path);
    final relative = path.split(name).join('/');
    if (!extra.remove(_saveKey(relative)) && !isSavePath(relative)) continue;
    if (item is! File || isUnsafeSaveExtension(relative)) {
      throw const FormatException('Unsafe save path');
    }
    files[name] = item;
  }
  if (extra.isNotEmpty) {
    throw const FormatException('Selected save file unavailable');
  }
  return files;
}

Future<Set<String>> selectedSaves(
  Directory root,
  StoragePaths paths,
  Directory game,
  InstalledRevision revision,
  ExtraSaveFiles? select,
  BuildManifest target,
) async {
  if (select == null) return {};
  final pathsList = await select(
    Directory(path.join(game.path, revision.folder)),
    revision.executable,
  );
  if (pathsList.isEmpty) return {};
  final own = revision.version == target.version
      ? target
      : await readInstallReceipt(root, paths, game, revision, target.id);
  final assets = own.files.map((f) => f.name.toLowerCase()).toSet();
  final selected = <String>{};
  for (final name in pathsList) {
    if (name.length > 2048 || !name.split('/').every(isValidBuildName)) {
      throw const FormatException('Invalid save selection');
    }
    if (!assets.contains(name.toLowerCase())) selected.add(_saveKey(name));
  }
  if (!identical(own, target) && selected.isNotEmpty) {
    final names = selected.map((s) => s.toLowerCase()).toSet();
    if (target.files.any((f) => names.contains(f.name.toLowerCase()))) {
      throw const FormatException('Selected save conflicts with a game file');
    }
  }
  return selected;
}

Future<void> carrySaves(
  Directory root,
  StoragePaths paths,
  Directory game,
  InstalledRevision source,
  InstalledRevision destination,
  BuildManifest manifest,
  ExtraSaveFiles? extraSaveFiles, {
  InstallRollback? rollback,
  void Function()? check,
}) async {
  final previous = Directory(path.join(game.path, source.folder));
  await guardInstallPath(root, paths, game, previous.path);
  if (!await previous.exists()) return;
  final release = Directory(path.join(game.path, destination.folder));
  final verify = check ?? () {};
  final saves = await embeddedSaves(
    root,
    paths,
    previous,
    verify,
    await selectedSaves(root, paths, game, source, extraSaveFiles, manifest),
  );
  await paths.verify();
  // Updates already target a fresh release. On rollback, stage the entire
  // snapshot before touching the inactive release's previous save slots.
  final stage = rollback != null ? await game.createTemp('restore-') : release;
  final digests = <String, Digest>{};
  try {
    for (final save in saves.entries) {
      verify();
      final target = File(path.join(stage.path, save.key));
      await guardInstallPath(
        root,
        paths,
        game,
        target.path,
        createParents: true,
      );
      await copyInstallFile(root, paths, save.value, target, verify);
      if (rollback != null) {
        await guardInstallPath(root, paths, game, target.path);
        digests[save.key] = await sha256.bind(target.openRead()).single;
      }
    }
    if (rollback == null) return;
    await paths.verify();
    final stale = await embeddedSaves(
      root,
      paths,
      release,
      verify,
      await selectedSaves(
        root,
        paths,
        game,
        destination,
        extraSaveFiles,
        manifest,
      ),
    );
    await paths.verify();
    if (stale.isNotEmpty) {
      // Preserve any overwritten or deleted slot outside the playable tree.
      final backup = await game.createTemp('prior-saves-');
      rollback.backup = backup;
      for (final file in stale.entries) {
        final target = File(path.join(backup.path, file.key));
        await guardInstallPath(
          root,
          paths,
          backup,
          target.path,
          createParents: true,
        );
        await guardInstallPath(root, paths, release, file.value.path);
        rollback.files.previous[file.value.path] = await file.value.rename(
          target.path,
        );
      }
    }
    await paths.verify();
    for (final name in saves.keys) {
      final target = File(path.join(release.path, name));
      await guardInstallPath(
        root,
        paths,
        game,
        target.path,
        createParents: true,
      );
      final staged = File(path.join(stage.path, name));
      await guardInstallPath(root, paths, stage, staged.path);
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SaveRecoveryRequired();
      }
      rollback.files.installed[await staged.rename(target.path)] =
          digests[name]!;
    }
  } finally {
    if (rollback != null) {
      await paths.verifyForCleanup();
      await guardInstallPath(root, paths, game, stage.path);
      await stage.delete(recursive: true);
    }
  }
}
