import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../../core/platform.dart';

/// Returns a `FileImage` for a local cover image path when the file exists.
ImageProvider? localFileImage(String? path) {
  final trimmed = path?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final file = File(trimmed);
  if (!file.existsSync()) return null;
  return FileImage(file);
}

/// Lists `.exe` files found directly inside [folderPath] (up to 50).
Future<List<String>> findExecutablesInFolder(String folderPath) async {
  final trimmed = folderPath.trim();
  if (trimmed.isEmpty || !isDesktop) return const [];
  final dir = Directory(trimmed);
  if (await FileSystemEntity.type(dir.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    return const [];
  }
  final results = <String>[];
  try {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.exe')) {
        results.add(p.basename(entity.path));
        if (results.length >= 50) break;
      }
    }
  } on FileSystemException {
    return const [];
  }
  results.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return results;
}

/// Launches a manually added local game executable inside [folderPath].
Future<void> launchLocalGame({
  required String folderPath,
  required String executablePath,
}) async {
  if (!isDesktop) {
    throw UnsupportedError('Local play requires Windows or Linux');
  }
  final folder = Directory(folderPath.trim());
  if (await FileSystemEntity.type(folder.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FileSystemException('Game folder not found');
  }
  final resolvedFolder = await folder.resolveSymbolicLinks();
  final rawExe = executablePath.trim();
  final candidatePath = p.isAbsolute(rawExe)
      ? rawExe
      : p.join(resolvedFolder, rawExe);
  final candidate = File(candidatePath);
  if (await FileSystemEntity.type(candidate.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const FileSystemException('Game executable not found');
  }
  final resolvedExe = await candidate.resolveSymbolicLinks();
  if (!p.isWithin(resolvedFolder, resolvedExe)) {
    throw const FileSystemException('Executable must stay inside game folder');
  }
  if (Platform.isWindows) {
    await Process.start(
      resolvedExe,
      const [],
      workingDirectory: resolvedFolder,
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    return;
  }
  if (Platform.isLinux) {
    final isExe = resolvedExe.toLowerCase().endsWith('.exe');
    await Process.start(
      isExe ? 'wine' : resolvedExe,
      isExe ? [resolvedExe] : const [],
      workingDirectory: resolvedFolder,
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    return;
  }
  throw UnsupportedError('Local play requires Windows or Linux');
}

/// Opens [folderPath] in the OS file manager without invoking a shell.
Future<bool> openLocalFolder(String folderPath) async {
  final trimmed = folderPath.trim();
  if (trimmed.isEmpty || !isDesktop) return false;
  final dir = Directory(trimmed);
  if (!await dir.exists()) return false;
  final resolved = await dir.resolveSymbolicLinks();
  try {
    if (Platform.isWindows) {
      await Process.start(
        'explorer.exe',
        [resolved],
        mode: ProcessStartMode.detached,
        runInShell: false,
      );
      return true;
    }
    if (Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [resolved],
        mode: ProcessStartMode.detached,
        runInShell: false,
      );
      return true;
    }
    return false;
  } on Object {
    return false;
  }
}

/// Returns true if [folderPath] exists as a directory on this device.
bool localFolderExists(String folderPath) {
  final trimmed = folderPath.trim();
  if (trimmed.isEmpty) return false;
  return Directory(trimmed).existsSync();
}
