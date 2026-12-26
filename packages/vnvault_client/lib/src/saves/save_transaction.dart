import 'dart:io';

import 'package:crypto/crypto.dart';

import '../save_paths.dart';
import '../save_recovery.dart';
import 'save_archive.dart';
import 'save_registry.dart';
import 'save_scanner.dart';

/// Atomically stages, swaps and rolls back local save files and approved
/// registry entries, guarded by a `.restore` journal marker.
final class SaveTransaction {
  SaveTransaction(this.roots, this.old, this.incoming)
    : _token = saveNonce(),
      _journal = File('${roots.marker}.restore');

  final SaveLocations roots;
  final SaveArchive? old;
  final SaveArchive incoming;
  final String _token;
  final File _journal;
  final _staged = <String, File>{};
  final _digests = <String, Digest>{};
  final _files = SaveFileChanges();
  final _changedRegistry = <String>[];
  var _ownsJournal = false;

  Future<void> execute() async {
    await roots.resolveExactKinds();
    roots.validateArchive(incoming);
    await roots.paths.verify();
    await roots.paths.check(roots.marker);
    if ((await readSaveArchive(roots))?.digest != old?.digest) {
      throw const SaveConflict();
    }
    try {
      await _stageIncomingFiles();
      await _createJournal();
      await _backupReplacedFiles();
      await _installStagedFiles();
      await _writeRegistryValues();
      await roots.paths.verify();
    } catch (_) {
      await _rollback();
      rethrow;
    }
    await roots.paths.verifyForCleanup();
    for (final backup in _files.previous.values) {
      await roots.paths.check(backup.path);
      await backup.delete();
    }
    await _finishCleanup();
  }

  Future<void> _stageIncomingFiles() async {
    for (final entry in incoming.items.entries) {
      if (roots.registry.containsKey(entry.key)) continue;
      final target = roots.resolveTarget(entry.key);
      await roots.paths.check(target, createParents: true);
      final temp = File(saveScratch(target, _token, 'part'));
      await roots.paths.check(temp.path);
      await temp.create(exclusive: true);
      _staged[target] = temp;
      _digests[target] = sha256.convert(entry.value);
      await temp.writeAsBytes(entry.value, flush: true);
    }
  }

  Future<void> _createJournal() async {
    await roots.paths.verify();
    await roots.paths.check(_journal.path, createParents: true);
    try {
      await _journal.create(exclusive: true);
    } on PathExistsException {
      throw const SaveRecoveryRequired();
    }
    _ownsJournal = true;
    await _journal.writeAsString(_token, flush: true);
    await roots.paths.verify();
  }

  Future<void> _backupReplacedFiles() async {
    final prior = old;
    if (prior == null) return;
    for (final name in prior.items.keys) {
      if (roots.registry.containsKey(name)) continue;
      final target = roots.resolveTarget(name);
      await roots.paths.check(target);
      final backup = saveScratch(target, _token, 'previous');
      await roots.paths.check(backup);
      if (await File(backup).exists()) throw const SaveRecoveryRequired();
      final moved = await File(target).rename(backup);
      _files.previous[target] = moved;
      // A save can change after the initial scan while downloads are
      // staged. Restore those exact bytes instead of discarding progress.
      if (await sha256.bind(moved.openRead()).single !=
          sha256.convert(prior.items[name]!)) {
        throw const SaveConflict();
      }
    }
    if (_files.previous.isNotEmpty) await roots.paths.verify();
  }

  Future<void> _installStagedFiles() async {
    for (final move in _staged.entries) {
      await roots.paths.check(move.value.path);
      await roots.paths.check(move.key);
      if (await FileSystemEntity.type(move.key, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SaveConflict();
      }
      _files.installed[await move.value.rename(move.key)] = _digests[move.key]!;
    }
  }

  Future<void> _writeRegistryValues() async {
    for (final entry in roots.registry.entries) {
      final slot = entry.value;
      final next = incoming.items[entry.key];
      final prior = old?.items[entry.key];
      // A device without registry support may publish a file-only save.
      // Missing values never authorize removing a player's local setting.
      if (next == null) continue;
      if (prior != null && next.first != prior.first) {
        throw const FormatException('Registry type mismatch');
      }
      _changedRegistry.add(entry.key);
      await roots.store!.write(slot.key, slot.name, next);
    }
  }

  Future<void> _rollback() async {
    // A failed registry write may have committed its last value. Try every
    // rollback even if access to a different file or value has been revoked.
    var incomplete = !await _files.undo(roots.paths);
    for (final name in _changedRegistry.reversed) {
      final slot = roots.registry[name]!;
      try {
        final current = await roots.store!.read(slot.key, slot.name);
        final prior = old?.items[name];
        if (sameRegistryValue(current, prior)) continue;
        if (!sameRegistryValue(current, incoming.items[name])) {
          incomplete = true;
          continue;
        }
        await roots.store!.write(slot.key, slot.name, prior);
      } on Object {
        incomplete = true;
      }
    }
    if (incomplete) throw const SaveRecoveryRequired();
    await _finishCleanup();
  }

  Future<void> _finishCleanup() async {
    await roots.paths.verifyForCleanup();
    for (final file in _staged.values) {
      await roots.paths.check(file.path);
      if (await file.exists()) await file.delete();
    }
    // Delete last. A missing volume or a failed rollback leaves the next
    // session blocked even if exact-file rules cannot see hidden backups.
    if (_ownsJournal) {
      await roots.paths.check(_journal.path);
      await _journal.delete();
    }
  }
}
