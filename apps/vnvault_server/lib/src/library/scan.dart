import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../filesystem/build_paths.dart';
import '../generated/protocol.dart';
import '../generated/serverpod.dart';

// Engines include their own executables, sometimes several directories below
// a title. Ignore only recognizable support paths and programs. Stopping at
// the first executable would hide episodes below a series launcher.
const _ignoredFolders = {
  ...excludedFolderNames,
  '_redist',
  '_commonredist',
  'redist',
  'node_modules',
  'plugins',
  'monobleedingedge',
};
final _helper = RegExp(
  r'^(?:unins\d*|uninstall|install(?:er)?|setup|update[r]?|patch(?:er)?|vc_?redist|dxsetup|dxwebsetup|crashreport(?:er)?)(?:$|[^a-z])'
  r'|^(?:unitycrashhandler(?:32|64)?|crashpad_handler|notification_helper|'
  r'python(?:[0-9.]+)?w?|7z[ag]?|unrar|xdelta3|nwjc|ffmpeg)\.exe$',
);

/// Discover candidates without executing games, reading file contents or
/// following links. Folder names are relative to an operator-selected root.
Future<List<LibraryEntry>> scan(Directory directory) async {
  final root = await directory.resolveSymbolicLinks();
  final pending = [Directory(root)];
  final entries = <LibraryEntry>[];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    final canonical = await current.resolveSymbolicLinks();
    if (canonical != root && !path.isWithin(root, canonical)) {
      throw const FileSystemException('Library directory changed during scan');
    }
    final candidates = <String>[];
    await for (final item in current.list(followLinks: false)) {
      final name = path.basename(item.path);
      final lower = name.toLowerCase();
      if (!isPortableName(name)) {
        continue;
      }
      if (item is Directory && !_ignoredFolders.contains(lower)) {
        pending.add(item);
      } else if (item is File &&
          lower.endsWith('.exe') &&
          !_helper.hasMatch(lower)) {
        candidates.add(name);
      }
    }
    if (candidates.isEmpty || canonical == root) continue;
    final title = path.basename(canonical);
    int rank(String exe) {
      final stem = path.basenameWithoutExtension(exe).toLowerCase();
      if (stem == title.toLowerCase()) return 0;
      // Some editions offer configuration through their only launcher.
      return const {
            'config',
            'configuration',
            'settings',
            'setting',
          }.contains(stem)
          ? 2
          : 1;
    }

    candidates.sort((a, b) {
      final score = rank(a) - rank(b);
      return score == 0 ? a.compareTo(b) : score;
    });
    entries.add(
      LibraryEntry(
        folder: path.split(path.relative(canonical, from: root)).join('/'),
        executable: candidates.first,
        title: title,
      ),
    );
  }
  entries.sort((a, b) => a.folder.compareTo(b.folder));
  return entries;
}

/// Preserve IDs and metadata on rescan. A missing mount must never purge the catalog.
Future<int> importLibrary(Session session, Directory directory) async {
  final entries = await scan(directory);
  if (entries.isEmpty) return 0;
  await session.db.transaction((transaction) async {
    for (var i = 0; i < entries.length; i += 500) {
      final batch = entries.skip(i).take(500).toList();
      final folders = batch.map((item) => item.folder).toSet();
      final saved = await LibraryEntry.db.find(
        session,
        where: (entry) => entry.folder.inSet(folders),
        transaction: transaction,
      );
      final executable = {
        for (final item in saved) item.folder: item.executable,
      };
      batch.removeWhere((item) => executable[item.folder] == item.executable);
      if (batch.isEmpty) continue;
      await LibraryEntry.db.upsert(
        session,
        batch,
        conflictColumns: (entry) => [entry.folder],
        updateColumns: (entry) => [entry.executable],
        transaction: transaction,
        noReturn: true,
      );
    }
  });
  return entries.length;
}
