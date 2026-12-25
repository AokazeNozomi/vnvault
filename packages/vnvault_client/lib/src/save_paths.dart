import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'storage_paths.dart';

/// Shared policy for imported snapshots and player files carried into a build.
final _unsafeSaveExtension = RegExp(
  r'\.(exe|com|msi|bat|ps1|cmd|dll|lnk|vbs|sh|scr|url|desktop|so)$',
  caseSensitive: false,
);

bool isUnsafeSaveExtension(String name) => _unsafeSaveExtension.hasMatch(name);

/// Do not upload a partially restored snapshot or silently discard a backup.
final class SaveRecoveryRequired implements Exception {
  const SaveRecoveryRequired();

  @override
  String toString() =>
      'Save restore interrupted. Recover the previous saves before syncing or updating.';
}

// These reserved names start with a dot, which player save names cannot do.
// Ordinary .part and .previous files can be player data.
final _restoreFile = RegExp(
  r'^\.vnvault-restore-[A-Za-z0-9_-]{16}\..+\.(part|previous)$',
);

bool isSaveStagingFile(String name) {
  final match = _restoreFile.firstMatch(name);
  if (match == null) return false;
  if (match[1] == 'previous') throw const SaveRecoveryRequired();
  return true;
}

String saveNonce() {
  final random = Random.secure();
  return base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
}

String saveScratch(String target, String token, String suffix) => p.join(
  p.dirname(target),
  '.vnvault-restore-$token.${p.basename(target)}.$suffix',
);

/// Only move back files this operation displaced. Never overwrite a different
/// file which appeared while the operation was being interrupted.
final class SaveFileChanges {
  final installed = <File, Digest>{};
  final previous = <String, File>{};

  // Move first so another writer cannot replace the live slot between the
  // content check and deletion. Keep a changed slot and its original backup.
  Future<bool> _discard(File file, Digest expected, StoragePaths paths) async {
    final scratch = saveScratch(file.path, saveNonce(), 'previous');
    await paths.check(file.path);
    await paths.check(scratch);
    if (await File(scratch).exists()) return false;
    final moved = await file.rename(scratch);
    try {
      if (await sha256.bind(moved.openRead()).single == expected) {
        await paths.check(moved.path);
        await moved.delete();
        return true;
      }
      return false;
    } finally {
      await paths.check(moved.path);
      if (await moved.exists()) {
        await paths.check(file.path);
        if (await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          await moved.rename(file.path);
        }
      }
    }
  }

  Future<bool> undo(StoragePaths paths) async {
    await paths.verifyForCleanup();
    var complete = true;
    for (final entry in installed.entries.toList().reversed) {
      try {
        if (!await _discard(entry.key, entry.value, paths)) complete = false;
      } on Object {
        complete = false;
      }
    }
    for (final backup in previous.entries) {
      try {
        await paths.check(backup.value.path);
        await paths.check(backup.key);
        if (await FileSystemEntity.type(backup.key, followLinks: false) !=
            FileSystemEntityType.notFound) {
          complete = false;
          continue;
        }
        await backup.value.rename(backup.key);
      } on Object {
        complete = false;
      }
    }
    return complete;
  }
}
