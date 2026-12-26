import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'archive_extractor.dart';
import 'patch.dart';
import 'paths.dart';
import 'safe_fs.dart';

final _jobIdPattern = RegExp(r'^[0-9a-f]{32}$');

/// Verify a staged archive, extract it safely on the library volume, and
/// atomically move it into either `managed/<targetName>` or
/// `Patches/<entryFolder>/<targetName>` without overwriting existing data.
Future<({String destination, int files})> promoteStagedArchive({
  required String inboxRoot,
  required Directory library,
  required String id,
  required String digest,
  required String stamp,
  required Future<Map<String, Object>> Function(String root, String name)
  describe,
  required String destinationKind,
  required String targetName,
  String? entryFolder,
  String? sevenZipPath,
  String? innoExtractPath,
}) async {
  PatchWorkspace? workspace;
  Directory? assembled;
  try {
    final validTarget = destinationKind == 'patch'
        ? isValidPatchDirectoryName(targetName)
        : portableName(targetName);
    if (!_jobIdPattern.hasMatch(id) || !isSha256Hex(digest) || !validTarget) {
      throw const FormatException('Invalid promotion target');
    }
    final String parentRelative;
    switch (destinationKind) {
      case 'game':
        parentRelative = 'managed';
      case 'patch':
        if (entryFolder == null || !portablePath(entryFolder)) {
          throw const FormatException('Invalid promotion target');
        }
        parentRelative = 'Patches/$entryFolder';
      default:
        throw const FormatException('Invalid promotion target');
    }
    final targetRelative = '$parentRelative/$targetName';
    if (!library.isAbsolute ||
        await FileSystemEntity.type(library.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable library');
    }
    final libraryRoot = await library.resolveSymbolicLinks();
    if (!path.equals(library.path, libraryRoot)) {
      throw const FileSystemException('Unsafe library');
    }
    final parentPath = path.joinAll([
      libraryRoot,
      ...parentRelative.split('/'),
    ]);
    final targetPath = path.join(parentPath, targetName);
    final ancestor = await verifiedAncestor(libraryRoot, parentRelative);
    if (await FileSystemEntity.type(targetPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Destination already exists');
    }

    final name = 'vnv-$id-$digest';
    if ((await describe(inboxRoot, name))['stamp'] != stamp) {
      throw StateError('Review this item again');
    }
    final stagedFile = File(path.join(inboxRoot, name));
    final actual = await sha256.bind(stagedFile.openRead()).single;
    if ((await describe(inboxRoot, name))['stamp'] != stamp) {
      throw StateError('Inbox item changed');
    }
    if (actual.toString() != digest) {
      throw const FormatException('Checksum mismatch');
    }

    workspace = PatchWorkspace(
      tempParent: Directory(ancestor),
      maxBytes: destinationKind == 'game'
          ? maxGamePromotionBytes
          : maxPatchBytes,
    );
    final extracted = await workspace.extract(
      stagedFile.path,
      sevenZipPath: sevenZipPath,
      innoExtractPath: innoExtractPath,
    );
    final stripped = stripSingleWrapperDirectory(extracted);
    if (stripped.isEmpty) {
      throw const FormatException('Archive is empty');
    }
    final sortedNames = stripped.keys.toList()..sort();
    for (final rel in sortedNames) {
      if (!portablePath(rel) || rel.split('/').any(excludedFromBuild)) {
        throw const FormatException('Unsafe archive entry');
      }
    }
    validateNoCaseCollisions(sortedNames);

    await ensureSafeDirectory(libraryRoot, parentRelative);
    if (await FileSystemEntity.type(targetPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Destination already exists');
    }
    assembled = await Directory(parentPath).createTemp('.vnvault-promote-');
    final assembledRoot = await assembled.resolveSymbolicLinks();
    for (final rel in sortedNames) {
      final source = stripped[rel]!;
      if (await FileSystemEntity.type(source.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FormatException('Unsafe extracted file');
      }
      final destination = path.joinAll([assembledRoot, ...rel.split('/')]);
      await Directory(path.dirname(destination)).create(recursive: true);
      await source.rename(destination);
    }

    if ((await describe(inboxRoot, name))['stamp'] != stamp) {
      throw StateError('Inbox item changed');
    }
    if (await FileSystemEntity.type(targetPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Destination already exists');
    }
    await assembled.rename(targetPath);
    assembled = null;
    return (destination: targetRelative, files: sortedNames.length);
  } finally {
    try {
      await assembled?.delete(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup of staging directory.
    }
    await workspace?.dispose();
  }
}
