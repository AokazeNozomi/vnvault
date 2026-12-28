import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../filesystem/build_paths.dart';
import '../filesystem/safe_filesystem.dart';
import 'downloads.dart';
import 'promoter.dart';

/// The inbox is a private, operator-owned directory separate from the library.
/// Only a verified download renamed into the flat vnv- namespace is managed.
/// Neither a caller nor an extension supplies a destination path.
class StoreInbox {
  StoreInbox(this.directory, this.library);

  final Directory directory;
  final Directory library;

  static final _name = RegExp(r'^vnv-([0-9a-f]{32})-([0-9a-f]{64})$');
  Future<void> _lock = Future<void>.value();

  Future<T> _withLock<T>(Future<T> Function() action) async {
    final previous = _lock;
    final release = Completer<void>();
    _lock = release.future;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
    }
  }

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
    if (!jobIdPattern.hasMatch(jobId)) {
      throw const FormatException('Invalid job ID');
    }
    final root = await _root();
    if (cancelled()) throw StateError('Cancelled');
    final temporary = await Directory(root).createTemp('pending-');
    Directory? folder;
    File? verified;
    try {
      final source = await download(temporary);
      final digest = path.basename(source.path);
      if (!isSha256Hex(digest) ||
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
    if (stat.type == FileSystemEntityType.notFound) {
      throw PathNotFoundException(location, const OSError(), 'Inbox item gone');
    }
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

  /// Describe a single staged item by [id] and SHA-256 [digest], returning
  /// `{id, sha256, bytes, modified, stamp}` without mutating the inbox.
  Future<Map<String, Object>> describeItem(String id, String digest) async {
    if (!jobIdPattern.hasMatch(id) || !isSha256Hex(digest)) {
      throw const FormatException('Invalid inbox item');
    }
    final root = await _root();
    return _describe(root, 'vnv-$id-$digest');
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
      final Map<String, Object> row;
      try {
        row = await _describe(root, name);
      } on PathNotFoundException {
        continue;
      }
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
  }) => _withLock(() async {
    // Serialize maintenance so removal cannot overlap a checksum read.
    final root = await _root();
    final name = 'vnv-$id-$digest';
    if (!jobIdPattern.hasMatch(id) ||
        !isSha256Hex(digest) ||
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
  });

  Future<({String destination, int files})> promote(
    String id,
    String digest,
    String stamp, {
    required PromotionTarget target,
    String? sevenZipPath,
    String? innoExtractPath,
    bool Function(Map<String, File> stripped)? acceptExtracted,
  }) => _withLock(() async {
    final root = await _root();
    return await promoteStagedArchive(
      inboxRoot: root,
      library: library,
      id: id,
      digest: digest,
      stamp: stamp,
      describe: _describe,
      target: target,
      sevenZipPath: sevenZipPath,
      innoExtractPath: innoExtractPath,
      acceptExtracted: acceptExtracted,
    );
  });
}
