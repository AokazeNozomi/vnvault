import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../builds/archives/archive_extractor.dart';
import '../builds/patch.dart';
import '../filesystem/build_paths.dart';
import '../filesystem/safe_filesystem.dart';

/// Thrown when an archive passes extraction and safety validation but is
/// rejected by an optional `acceptExtracted` predicate (for example, when
/// auto-importing a patch or non-game archive with no launchable executable).
final class NonLaunchableArchiveException implements Exception {
  const NonLaunchableArchiveException();

  @override
  String toString() =>
      'NonLaunchableArchiveException: archive contains no launchable executable';
}

/// Thrown when a promotion target already exists in the library.
/// Extends [StateError] so callers and tests expecting `StateError` remain
/// compatible while auto-import can match it directly.
final class DestinationExistsException extends StateError {
  DestinationExistsException() : super('Destination already exists');
}

sealed class PromotionTarget {
  const PromotionTarget(this.targetName);
  final String targetName;

  int get maxBytes;
  String get parentRelative;
  String get targetRelative => '$parentRelative/$targetName';
  void validate();
}

final class GamePromotionTarget extends PromotionTarget {
  const GamePromotionTarget(super.targetName);

  @override
  int get maxBytes => maxGamePromotionBytes;

  @override
  String get parentRelative => 'managed';

  @override
  void validate() {
    if (!isPortableName(targetName)) {
      throw const FormatException('Invalid promotion target');
    }
  }
}

final class PatchPromotionTarget extends PromotionTarget {
  const PatchPromotionTarget({
    required String targetName,
    required this.entryFolder,
  }) : super(targetName);

  final String entryFolder;

  @override
  int get maxBytes => maxPatchBytes;

  @override
  String get parentRelative => 'Patches/$entryFolder';

  @override
  void validate() {
    if (!isValidPatchDirectoryName(targetName) ||
        !isPortablePath(entryFolder)) {
      throw const FormatException('Invalid promotion target');
    }
  }
}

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
  required PromotionTarget target,
  String? sevenZipPath,
  String? innoExtractPath,
  bool Function(Map<String, File> stripped)? acceptExtracted,
}) async {
  PatchWorkspace? workspace;
  Directory? assembled;
  try {
    target.validate();
    if (!jobIdPattern.hasMatch(id) || !isSha256Hex(digest)) {
      throw const FormatException('Invalid promotion target');
    }
    final parentRelative = target.parentRelative;
    final targetName = target.targetName;
    final targetRelative = target.targetRelative;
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
      throw DestinationExistsException();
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
      maxBytes: target.maxBytes,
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
      if (!isPortablePath(rel) || rel.split('/').any(excludedFromBuild)) {
        throw const FormatException('Unsafe archive entry');
      }
    }
    validateNoCaseCollisions(sortedNames);

    if (acceptExtracted != null && !acceptExtracted(stripped)) {
      throw const NonLaunchableArchiveException();
    }

    await ensureSafeDirectory(libraryRoot, parentRelative);
    if (await FileSystemEntity.type(targetPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw DestinationExistsException();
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
      throw DestinationExistsException();
    }
    await inheritDirectoryTreePermissions(assembledRoot, parentPath);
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
