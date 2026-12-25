import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../builds/archive_extractor.dart';
import '../builds/patch.dart';
import '../builds/paths.dart';
import 'downloads.dart';

/// The inbox is a private, operator-owned directory separate from the library.
/// Only a verified download renamed into the flat vnv- namespace is managed.
/// Neither a caller nor an extension supplies a destination path.
class StoreInbox {
  StoreInbox(this.directory, this.library);

  final Directory directory;
  final Directory library;

  static final _name = RegExp(r'^vnv-([0-9a-f]{32})-([0-9a-f]{64})$');
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  bool _checking = false;

  Future<String> _root() async {
    if (!directory.isAbsolute ||
        await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable inbox');
    }
    final root = await directory.resolveSymbolicLinks();
    final source = await library.resolveSymbolicLinks();
    if (!path.equals(directory.path, root) ||
        path.equals(root, source) ||
        path.isWithin(root, source) ||
        path.isWithin(source, root)) {
      throw const FileSystemException('Unsafe inbox');
    }
    return root;
  }

  Future<Receipt> stage(
    String jobId,
    bool Function() cancelled,
    Future<File> Function(Directory stage) download,
  ) async {
    if (!_id.hasMatch(jobId)) throw const FormatException('Invalid job ID');
    final root = await _root();
    if (cancelled()) throw StateError('Cancelled');
    final temporary = await Directory(root).createTemp('pending-');
    Directory? folder;
    File? verified;
    try {
      final source = await download(temporary);
      final digest = path.basename(source.path);
      if (!_digest.hasMatch(digest) ||
          !path.equals(source.parent.parent.path, temporary.path)) {
        throw const FileSystemException('Invalid staged download');
      }
      final relative = path
          .relative(source.path, from: root)
          .split(path.separator)
          .join('/');
      verified = File(
        await checkedPath(root, relative, FileSystemEntityType.file),
      );
      folder = verified.parent;
      final size = await verified.length();
      final target = path.join(root, 'vnv-$jobId-$digest');
      if (await FileSystemEntity.type(target, followLinks: false) !=
              FileSystemEntityType.notFound ||
          cancelled()) {
        throw StateError('Download unavailable');
      }
      await verified.rename(target);
      verified = null;
      return (digest: digest, bytes: size);
    } finally {
      // Never recursively remove an unexpected entry. Empty scratch directories
      // can be inspected by the operator if cleanup is interrupted.
      try {
        await verified?.delete();
        await folder?.delete();
        await temporary.delete();
      } on FileSystemException {
        // A successful rename must not look like a failed download.
      }
    }
  }

  Future<Map<String, Object>> _describe(String root, String name) async {
    final match = _name.firstMatch(name);
    if (match == null) throw const FormatException('Invalid inbox item');
    final location = await checkedPath(root, name, FileSystemEntityType.file);
    final stat = await FileStat.stat(location);
    if (stat.type != FileSystemEntityType.file || stat.size < 0) {
      throw const FileSystemException('Unavailable inbox item');
    }
    final stamp = jsonEncode([
      name,
      stat.size,
      stat.modified.microsecondsSinceEpoch,
      stat.changed.microsecondsSinceEpoch,
    ]);
    return {
      'id': match[1]!,
      'sha256': match[2]!,
      'bytes': stat.size,
      'modified': stat.modified.toUtc().toIso8601String(),
      'stamp': sha256.convert(utf8.encode(stamp)).toString(),
    };
  }

  Future<Map<String, Object>> list(int page) async {
    const perPage = 25;
    if (page < 1 || page > 100000) throw RangeError('Invalid page');
    final root = await _root();
    final files = <Map<String, Object>>[];
    var bytes = 0;
    await for (final entry in Directory(root).list(followLinks: false)) {
      final name = path.basename(entry.path);
      if (entry is! File || !_name.hasMatch(name)) continue;
      final row = await _describe(root, name);
      bytes += row['bytes'] as int;
      files.add(row);
    }
    files.sort((a, b) {
      final order = (b['modified'] as String).compareTo(
        a['modified'] as String,
      );
      return order == 0
          ? (a['id'] as String).compareTo(b['id'] as String)
          : order;
    });
    return {
      'configured': true,
      'count': files.length,
      'stagedBytes': bytes,
      'items': files.skip((page - 1) * perPage).take(perPage).toList(),
      'more': files.length > page * perPage,
    };
  }

  Future<bool> check(
    String id,
    String digest,
    String stamp, {
    required bool remove,
  }) async {
    // Serialize maintenance so removal cannot overlap a checksum read.
    if (_checking) throw StateError('Inbox busy');
    _checking = true;
    try {
      final root = await _root();
      final name = 'vnv-$id-$digest';
      if (!_id.hasMatch(id) ||
          !_digest.hasMatch(digest) ||
          (await _describe(root, name))['stamp'] != stamp) {
        throw StateError('Review this item again');
      }
      final file = File(path.join(root, name));
      if (remove) {
        await file.delete();
        return true;
      }
      final actual = await sha256.bind(file.openRead()).single;
      if ((await _describe(root, name))['stamp'] != stamp) {
        throw StateError('Inbox item changed');
      }
      return actual.toString() == digest;
    } finally {
      _checking = false;
    }
  }

  /// Verify a staged archive, extract it safely on the library volume, and
  /// atomically move it into either `managed/<targetName>` or
  /// `Patches/<entryFolder>/<targetName>` without overwriting existing data.
  Future<({String destination, int files})> promote(
    String id,
    String digest,
    String stamp, {
    required String destinationKind,
    required String targetName,
    String? entryFolder,
    String? sevenZipPath,
    String? innoExtractPath,
  }) async {
    if (_checking) throw StateError('Inbox busy');
    _checking = true;
    PatchWorkspace? workspace;
    Directory? assembled;
    try {
      if (!_id.hasMatch(id) ||
          !_digest.hasMatch(digest) ||
          !portableName(targetName)) {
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
      final root = await _root();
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
      final ancestor = await _verifiedAncestor(libraryRoot, parentRelative);
      if (await FileSystemEntity.type(targetPath, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('Destination already exists');
      }

      final name = 'vnv-$id-$digest';
      if ((await _describe(root, name))['stamp'] != stamp) {
        throw StateError('Review this item again');
      }
      final stagedFile = File(path.join(root, name));
      final actual = await sha256.bind(stagedFile.openRead()).single;
      if ((await _describe(root, name))['stamp'] != stamp) {
        throw StateError('Inbox item changed');
      }
      if (actual.toString() != digest) {
        throw const FormatException('Checksum mismatch');
      }

      workspace = PatchWorkspace(tempParent: Directory(ancestor));
      final extracted = await workspace.extract(
        stagedFile.path,
        sevenZipPath: sevenZipPath,
        innoExtractPath: innoExtractPath,
      );
      final stripped = stripSingleWrapperDirectory(extracted);
      if (stripped.isEmpty) {
        throw const FormatException('Archive is empty');
      }
      final seen = <String>{};
      final parents = <String>{};
      final sortedNames = stripped.keys.toList()..sort();
      for (final rel in sortedNames) {
        if (!portablePath(rel) || rel.split('/').any(excludedFromBuild)) {
          throw const FormatException('Unsafe archive entry');
        }
        final lower = rel.toLowerCase();
        if (!seen.add(lower) || parents.contains(lower)) {
          throw const FormatException('Ambiguous archive entry');
        }
        for (
          var i = lower.indexOf('/');
          i >= 0;
          i = lower.indexOf('/', i + 1)
        ) {
          final prefix = lower.substring(0, i);
          if (seen.contains(prefix)) {
            throw const FormatException('Ambiguous archive directory');
          }
          parents.add(prefix);
        }
      }

      await _ensureSafeDirectory(libraryRoot, parentRelative);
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

      if ((await _describe(root, name))['stamp'] != stamp) {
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
      _checking = false;
    }
  }

  Future<String> _verifiedAncestor(
    String libraryRoot,
    String relativePath,
  ) async {
    var current = libraryRoot;
    for (final segment in relativePath.split('/')) {
      final candidate = path.join(current, segment);
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type == FileSystemEntityType.notFound) break;
      if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Unsafe destination');
      }
      final resolved = await Directory(candidate).resolveSymbolicLinks();
      if (!path.isWithin(libraryRoot, resolved) ||
          !path.equals(resolved, candidate)) {
        throw const FileSystemException('Unsafe destination');
      }
      current = resolved;
    }
    return current;
  }

  Future<void> _ensureSafeDirectory(
    String libraryRoot,
    String relativePath,
  ) async {
    var current = libraryRoot;
    for (final segment in relativePath.split('/')) {
      final candidate = path.join(current, segment);
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await Directory(candidate).create();
      } else if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Unsafe destination');
      }
      final resolved = await Directory(candidate).resolveSymbolicLinks();
      if (!path.isWithin(libraryRoot, resolved) ||
          !path.equals(resolved, candidate)) {
        throw const FileSystemException('Unsafe destination');
      }
      current = resolved;
    }
  }
}
