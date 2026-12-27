import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

/// Both the library root and temporary cache are controlled by the operator.
/// Reject link traversal even when a link points back into the same root.
Future<String> checkedPath(
  String root,
  String relative,
  FileSystemEntityType type,
) async {
  if (!isPortablePath(relative)) {
    throw const FormatException('Invalid library path');
  }
  final candidate = path.joinAll([root, ...relative.split('/')]);
  final actual = await FileSystemEntity.type(candidate, followLinks: false);
  if (actual == FileSystemEntityType.notFound) {
    throw PathNotFoundException(
      candidate,
      const OSError(),
      'Unavailable library entry',
    );
  }
  if (actual != type) {
    throw const FileSystemException('Unavailable library entry');
  }
  final resolved = await File(candidate).resolveSymbolicLinks();
  if (!path.isWithin(root, resolved) || !path.equals(resolved, candidate)) {
    throw const FileSystemException('Invalid library entry');
  }
  return resolved;
}

Future<String> verifiedAncestor(String libraryRoot, String relativePath) async {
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

Future<void> ensureSafeDirectory(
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

/// Writes [contents] to a temporary sibling directory inside [target]'s parent
/// and atomically renames it into place so readers never observe partial data.
Future<void> writeFileAtomic(
  File target,
  String contents, {
  String tempPrefix = 'write-',
  String stagedName = 'payload',
}) async {
  final parent = target.parent;
  await parent.create(recursive: true);
  final temporary = await parent.createTemp(tempPrefix);
  final staged = File(path.join(temporary.path, stagedName));
  try {
    await staged.writeAsString(contents, flush: true);
    await staged.rename(target.path);
  } finally {
    try {
      if (await staged.exists()) await staged.delete();
      if (await temporary.exists()) await temporary.delete();
    } on FileSystemException {
      // Best-effort cleanup after atomic write attempt.
    }
  }
}

bool _isTransientFilesystemError(FileSystemException error) {
  if (error is PathNotFoundException) return true;
  final code = error.osError?.errorCode;
  return code == 2 || (Platform.isWindows && code == 32);
}

Future<void> restoreOwnerPermissions(String directory) async {
  if (Platform.isWindows) return;
  final chmod = await File('/usr/bin/chmod').exists()
      ? '/usr/bin/chmod'
      : await File('/bin/chmod').exists()
      ? '/bin/chmod'
      : null;
  if (chmod == null) return;
  try {
    if (!await Directory(directory).exists()) return;
    await Process.run(
      chmod,
      ['-R', 'u+rwx', '--', directory],
      environment: const {'LC_ALL': 'C'},
      includeParentEnvironment: false,
    );
  } on ProcessException {
    // Best-effort permission restoration for cleanup.
  } on FileSystemException {
    // Best-effort permission restoration for cleanup.
  }
}

Future<({int bytes, int count, bool unreadable})> measureDirectory(
  String rootPath,
) async {
  var total = 0;
  var count = 0;
  final pending = <Directory>[Directory(rootPath)];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    try {
      await for (final entity in current.list(followLinks: false)) {
        count++;
        try {
          final type = await FileSystemEntity.type(
            entity.path,
            followLinks: false,
          );
          if (type == FileSystemEntityType.directory) {
            pending.add(Directory(entity.path));
          } else if (type == FileSystemEntityType.file) {
            final stat = await FileStat.stat(entity.path);
            if (stat.size > 0) total += stat.size;
          }
        } on FileSystemException catch (error) {
          if (!_isTransientFilesystemError(error)) {
            return (bytes: total, count: count, unreadable: true);
          }
        }
      }
    } on FileSystemException catch (error) {
      if (!_isTransientFilesystemError(error)) {
        return (bytes: total, count: count, unreadable: true);
      }
    }
  }
  return (bytes: total, count: count, unreadable: false);
}
