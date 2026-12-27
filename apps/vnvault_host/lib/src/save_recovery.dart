import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/saves.dart';

/// A private inbox for single-use operator decisions. Both revision IDs are
/// immutable. A decision is valid only for this host, title and exact pair.
final class SaveRecovery {
  SaveRecovery._(this._dir, this._host);

  final Directory _dir;
  final String _host;

  static Future<SaveRecovery> open(
    String directoryPath,
    String host,
    Iterable<String> gameRoots,
  ) async {
    final dir = Directory(directoryPath);
    if (!dir.isAbsolute || path.equals(dir.parent.path, dir.path)) {
      throw StateError('Expected a private, absolute recovery directory');
    }
    final resolved = await dir.resolveSymbolicLinks();
    if (!path.equals(dir.path, resolved) ||
        Platform.isLinux && (await dir.stat()).mode & 0x3f != 0) {
      throw StateError('Expected a private, absolute recovery directory');
    }
    for (final root in gameRoots) {
      final game = await Directory(root).resolveSymbolicLinks();
      if (path.equals(game, resolved) ||
          path.isWithin(game, resolved) ||
          path.isWithin(resolved, game)) {
        throw StateError('Keep save approvals outside game storage');
      }
    }
    return SaveRecovery._(Directory(resolved), host);
  }

  File _file(int entry, String type) => File('${_dir.path}/$entry.$type.json');

  /// Take the decision before reading it. A network failure, failed restore
  /// or superseding save requires a new review instead of automatic replay.
  Future<String?> _claim(int entry) async {
    final file = _file(entry, 'approved');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw StateError('Expected a regular approval file');
    }
    final stage = await _dir.createTemp('.claim-');
    try {
      final claimed = await file.rename('${stage.path}/approval');
      if (await FileSystemEntity.type(claimed.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await claimed.length() > 4096) {
        return null;
      }
      return await claimed.readAsString();
    } finally {
      await stage.delete(recursive: true);
    }
  }

  Future<void> _publish(int entry, String text) async {
    final stage = await _dir.createTemp('.review-');
    try {
      final file = File('${stage.path}/review');
      await file.writeAsString(text, flush: true);
      await file.rename(_file(entry, 'review').path);
    } finally {
      await stage.delete(recursive: true);
    }
  }

  String _review(int entry, SaveSnapshot branch, SaveSnapshot head) {
    Map<String, Object> summary(SaveSnapshot save) => {
      'id': save.id,
      'createdAt': save.createdAt.toUtc().toIso8601String(),
      'files': save.files,
      'bytes': save.bytes,
      'digest': save.digest,
    };
    return const JsonEncoder.withIndent('  ').convert({
      'host': _host,
      'entry': entry,
      'preserved': summary(branch),
      'restore': summary(head),
    });
  }

  Future<SaveSnapshot?> beforeLaunch(SaveSync sync) async {
    final approval = await _claim(sync.id);
    try {
      return await sync.beforeLaunch();
    } on SaveConflict catch (conflict) {
      final branch = conflict.preserved;
      if (branch == null || !branch.conflict) rethrow;
      final all = await sync.history();
      final head = all.singleWhere((save) => save.current);
      if (!all.any(
        (save) =>
            save.conflict &&
            save.id == branch.id &&
            save.digest == branch.digest,
      )) {
        rethrow;
      }
      final review = _review(sync.id, branch, head);
      if (approval != review) {
        await _publish(sync.id, review);
        rethrow;
      }
      // restore checks the current ID again after downloading and preserves
      // any divergent local files before replacing them.
      await sync.restore(head.id, reviewedHistory: all);
      final selected = await sync.beforeLaunch();
      if (selected?.id != head.id) throw const SaveConflict();
      return selected;
    }
  }
}
