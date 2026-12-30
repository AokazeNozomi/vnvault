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
    final created = type == FileSystemEntityType.notFound;
    if (created) {
      await Directory(candidate).create();
    } else if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('Unsafe destination');
    }
    final resolved = await Directory(candidate).resolveSymbolicLinks();
    if (!path.isWithin(libraryRoot, resolved) ||
        !path.equals(resolved, candidate)) {
      throw const FileSystemException('Unsafe destination');
    }
    if (created) {
      await inheritDirectoryMode(resolved, current);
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

/// Derives a safe directory mode from [parentMode], inheriting `setgid`
/// (`02000`) and `rwx` bits while dropping `setuid` (`04000`), `sticky`
/// (`01000`), and world-write (`00002`), and ensuring owner `rwx` (`00700`).
int derivedDirectoryModeFromParent(int parentMode) => (parentMode & 0x5FD) | 0x1C0;

/// Derives a safe regular-file mode from [dirMode], stripping execute and all
/// special bits (including `setgid`) and world-write, while ensuring owner
/// `rw` (`00600`).
int derivedFileModeFromDirectory(int dirMode) => (dirMode & 0x1B4) | 0x180;

Future<String?> _findChmod() async {
  if (await File('/usr/bin/chmod').exists()) return '/usr/bin/chmod';
  if (await File('/bin/chmod').exists()) return '/bin/chmod';
  return null;
}

Future<void> _runChmodBatched(
  String chmod,
  String modeOctal,
  List<String> paths,
) async {
  const chunkSize = 200;
  for (var i = 0; i < paths.length; i += chunkSize) {
    final end = i + chunkSize < paths.length ? i + chunkSize : paths.length;
    final chunk = paths.sublist(i, end);
    try {
      final result = await Process.run(
        chmod,
        [modeOctal, '--', ...chunk],
        environment: const {'LC_ALL': 'C'},
        includeParentEnvironment: false,
      );
      if (result.exitCode != 0) {
        stderr.writeln(
          'Permission alignment failed (exit ${result.exitCode}) for mode $modeOctal.',
        );
      }
    } on ProcessException {
      // Best-effort permission alignment on non-POSIX or restricted mounts.
    } on FileSystemException {
      // Best-effort permission alignment on non-POSIX or restricted mounts.
    }
  }
}

/// Aligns [directory]'s POSIX mode with [parentDirectory] using
/// [derivedDirectoryModeFromParent]. No-op on Windows.
Future<void> inheritDirectoryMode(
  String directory,
  String parentDirectory,
) async {
  if (Platform.isWindows) return;
  final chmod = await _findChmod();
  if (chmod == null) return;
  final FileStat parentStat;
  try {
    parentStat = await FileStat.stat(parentDirectory);
    if (await FileSystemEntity.type(directory, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
  } on FileSystemException {
    return;
  }
  if (parentStat.type != FileSystemEntityType.directory) return;
  final dirMode = derivedDirectoryModeFromParent(parentStat.mode);
  await _runChmodBatched(
    chmod,
    dirMode.toRadixString(8).padLeft(4, '0'),
    [directory],
  );
}

/// Aligns [rootDirectory] and every regular subdirectory/file within it to
/// permissions inherited from [parentDirectory], never following or modifying
/// symbolic links. No-op on Windows.
Future<void> inheritDirectoryTreePermissions(
  String rootDirectory,
  String parentDirectory,
) async {
  if (Platform.isWindows) return;
  final chmod = await _findChmod();
  if (chmod == null) return;
  final FileStat parentStat;
  try {
    parentStat = await FileStat.stat(parentDirectory);
    if (await FileSystemEntity.type(rootDirectory, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
  } on FileSystemException {
    return;
  }
  if (parentStat.type != FileSystemEntityType.directory) return;
  final dirMode = derivedDirectoryModeFromParent(parentStat.mode);
  final fileMode = derivedFileModeFromDirectory(dirMode);
  final dirs = <String>[rootDirectory];
  final files = <String>[];
  final pending = <Directory>[Directory(rootDirectory)];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    try {
      await for (final entity in current.list(followLinks: false)) {
        final type = await FileSystemEntity.type(
          entity.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.directory) {
          dirs.add(entity.path);
          pending.add(Directory(entity.path));
        } else if (type == FileSystemEntityType.file) {
          files.add(entity.path);
        }
      }
    } on FileSystemException {
      // Skip unreadable entries while aligning accessible paths.
    }
  }
  await _runChmodBatched(
    chmod,
    dirMode.toRadixString(8).padLeft(4, '0'),
    dirs,
  );
  await _runChmodBatched(
    chmod,
    fileMode.toRadixString(8).padLeft(4, '0'),
    files,
  );
}

Future<void> restoreOwnerPermissions(String directory) async {
  if (Platform.isWindows) return;
  final chmod = await _findChmod();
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
