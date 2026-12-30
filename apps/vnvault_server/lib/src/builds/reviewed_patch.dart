import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../filesystem/build_paths.dart';
import '../filesystem/safe_filesystem.dart';

/// Local operator tooling only. The service never starts an installer.
typedef PatchRunner = Future<int> Function(
  File installer,
  Directory prefix,
  Directory game,
);

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).single).toString();

Future<void> _canonical(FileSystemEntity item) async {
  if (!path.isAbsolute(item.path) ||
      !path.equals(item.path, await item.resolveSymbolicLinks())) {
    throw const FormatException('Use absolute paths without links');
  }
}

Future<Map<String, File>> _contents(
  Directory root, {
  required bool base,
}) async {
  await _canonical(root);
  final names = <String>{};
  final result = <String, File>{};
  var total = 0;
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    final parts = path.split(path.relative(entry.path, from: root.path));
    final name = parts.join('/');
    if (entry is Link) throw const FormatException('Linked patch content');
    if (base && parts.any(excludedFromBuild)) continue;
    if (!isPortablePath(name) ||
        parts.any(excludedFromBuild) ||
        !names.add(name.toLowerCase())) {
      throw FormatException('Unsupported patch path: $name');
    }
    if (entry is Directory) continue;
    final file = File(
      await checkedPath(root.path, name, FileSystemEntityType.file),
    );
    total += await file.length();
    if (total > maxBuildBytes || result.length >= maxFiles) {
      throw const FormatException('Game exceeds build limits');
    }
    result[name] = file;
  }
  return result;
}

/// Prepare an offline, executable-pinned overlay in a new review directory.
/// The caller must isolate the installer from any real library or credentials.
/// Only the sanitized copy is used as the installation target.
Future<void> prepareReviewedPatch({
  required File gameExecutable,
  required File installer,
  required String installerSha256,
  required Directory output,
  required PatchRunner run,
}) async {
  final base = gameExecutable.parent;
  final executable = path.basename(gameExecutable.path);
  final name = path.basename(output.path);
  final overlay = '$name-overlay';
  final recipe = '$name.vvpatch';
  await _canonical(base);
  await _canonical(installer);
  await _canonical(output.parent);
  if (!path.isAbsolute(output.path) ||
      path.dirname(base.path) == base.path ||
      path.isWithin(base.path, output.path) ||
      !isPortableName(name) ||
      !isPortableName(overlay) ||
      !isPortableName(recipe) ||
      !isPortableName(executable) ||
      !executable.toLowerCase().endsWith('.exe') ||
      !installer.path.toLowerCase().endsWith('.exe') ||
      !isSha256Hex(installerSha256) ||
      !await installer.exists() ||
      await installer.length() > maxPatchBytes ||
      await FileSystemEntity.type(output.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
    throw const FormatException(
      'Expected a game, reviewed installer and unused output path outside the game',
    );
  }

  final original = await _contents(base, base: true);
  if (!original.containsKey(executable)) {
    throw const FormatException('Missing game executable');
  }
  final scratch = await Directory.systemTemp.createTemp('vnvault-review-');
  try {
    final setup = await installer.copy(path.join(scratch.path, 'setup.exe'));
    if (await _digest(setup) != installerSha256) {
      throw const FormatException('Installer digest mismatch');
    }
    final prefix = Directory(path.join(scratch.path, 'prefix'));
    final game = Directory(path.join(prefix.path, 'drive_c', 'VNVault'));
    await game.create(recursive: true);
    final before = <String, String>{};
    for (final entry in original.entries) {
      final target = File(path.joinAll([game.path, ...entry.key.split('/')]));
      await target.parent.create(recursive: true);
      // A read-only source can have mode 0444. File.copy preserves this
      // on Linux, but the disposable installer target must be writable.
      await entry.value.openRead().pipe(target.openWrite());
      before[entry.key] = await _digest(target);
    }
    if (await run(setup, prefix, game) != 0) {
      throw StateError('Installer did not finish successfully');
    }

    final after = await _contents(game, base: false);
    if (!after.keys.toSet().containsAll(before.keys)) {
      throw const FormatException(
        'An overlay cannot remove or rename base files',
      );
    }
    // Publish the recipe and payload together, on the output filesystem.
    final staged = await output.parent.createTemp('.vnvault-review-');
    try {
      var count = 0, bytes = 0;
      for (final entry in after.entries) {
        final hash = await _digest(entry.value);
        if (before[entry.key] == hash) continue;
        bytes += await entry.value.length();
        if (entry.key.toLowerCase().endsWith('.xdelta') ||
            bytes > maxPatchBytes) {
          throw const FormatException('Unsupported patch payload or size');
        }
        final target = File(
          path.joinAll([staged.path, overlay, ...entry.key.split('/')]),
        );
        await target.parent.create(recursive: true);
        if (await _digest(await entry.value.copy(target.path)) != hash) {
          throw const FormatException('Installer output changed during review');
        }
        count++;
      }
      if (count == 0) throw const FormatException('No changed files');
      await File(path.join(staged.path, recipe)).writeAsString(
        jsonEncode({
          'requires': {executable: before[executable]},
          'layers': [overlay],
        }),
        flush: true,
      );
      if (await FileSystemEntity.type(output.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('Output path already exists');
      }
      await inheritDirectoryTreePermissions(staged.path, output.parent.path);
      await staged.rename(output.path);
    } catch (_) {
      await staged.delete(recursive: true);
      rethrow;
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}
