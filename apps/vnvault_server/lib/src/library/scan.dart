import 'dart:io';

import 'package:path/path.dart' as path;

import '../generated/protocol.dart';
import '../generated/serverpod.dart';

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
      if (name.startsWith('.') || name.contains(RegExp(r'[\x00-\x1f\\:]'))) {
        continue;
      }
      if (item is Directory &&
          !{
            'patches',
            '_redist',
            'redist',
            'savedata',
            'saves',
          }.contains(lower)) {
        pending.add(item);
      } else if (item is File &&
          lower.endsWith('.exe') &&
          !RegExp(
            r'^(unins|install|setup|update|patch|vc_redist|dxsetup|crashreport)',
          ).hasMatch(lower)) {
        candidates.add(name);
      }
    }
    if (candidates.isEmpty || canonical == root) continue;
    final title = path.basename(canonical);
    int rank(String exe) =>
        path.basenameWithoutExtension(exe).toLowerCase() == title.toLowerCase()
        ? 0
        : 1;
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
