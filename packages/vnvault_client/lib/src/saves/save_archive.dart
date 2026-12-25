import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../save_recovery.dart';
import '../save_paths.dart';
import 'ludusavi_rules.dart';
import 'windows_registry.dart';

const maxSaveBytes = 32 * 1024 * 1024;
const saveChunkSize = 8192;
final saveHashPattern = RegExp(r'^[0-9a-f]{64}$');

final class SaveSnapshot {
  SaveSnapshot.fromMap(Map<String, dynamic> value)
    : id = value['id'] as String,
      parent = value['parent'] as String?,
      createdAt = DateTime.parse(value['createdAt'] as String),
      files = value['files'] as int,
      bytes = value['bytes'] as int,
      digest = value['digest'] as String,
      current = value['current'] as bool,
      conflict = value['conflict'] as bool {
    if (!saveHashPattern.hasMatch(id) ||
        !saveHashPattern.hasMatch(digest) ||
        files < 1 ||
        files > maxSaveFiles ||
        bytes < 1 ||
        bytes > maxSaveBytes) {
      throw const FormatException('Invalid save metadata');
    }
  }
  final String id;
  final String? parent;
  final DateTime createdAt;
  final int files;
  final int bytes;
  final String digest;
  final bool current;
  final bool conflict;
}

final class SaveConflict implements Exception {
  const SaveConflict({this.preserved});
  final SaveSnapshot? preserved;
  @override
  String toString() =>
      'Save files differ. Choose a snapshot to restore or explicitly keep local progress.';
}

// Each entry is a big-endian pair of uint32 lengths followed by UTF-8 name
// and raw bytes. The encoded directory is a configured label, never an OS path.
class SaveArchive {
  SaveArchive(this.data, this.items);
  final Uint8List data;
  final Map<String, Uint8List> items;
  late final digest = sha256.convert(data).toString();

  static SaveArchive unpack(Uint8List data, int count) {
    final header = ByteData.sublistView(data);
    var at = 0;
    final items = <String, Uint8List>{};
    for (var i = 0; i < count; i++) {
      if (at + 8 > data.length) {
        throw const FormatException('Invalid save header');
      }
      final nameLength = header.getUint32(at);
      final length = header.getUint32(at + 4);
      at += 8;
      if (nameLength > 4096 || at + nameLength + length > data.length) {
        throw const FormatException('Invalid save entry');
      }
      final name = utf8.decode(
        Uint8List.sublistView(data, at, at + nameLength),
      );
      at += nameLength;
      if (items.containsKey(name)) {
        throw const FormatException('Duplicate save name');
      }
      items[name] = Uint8List.sublistView(data, at, at + length);
      at += length;
    }
    if (at != data.length) throw const FormatException('Unexpected save bytes');
    return SaveArchive(data, items);
  }

  void validate(SaveLocations roots) {
    final names = <String>{};
    final directories = <String>{};
    final destinations = <String>{};
    for (final name in items.keys) {
      if (roots.registry.containsKey(name)) {
        validateRegistryValue(items[name]!);
        continue;
      }
      final parts = name.split('/');
      if (parts.length < 2 ||
          parts.length > 32 ||
          !roots.files.containsKey(parts.first) ||
          !roots.files[parts.first]!.matches(parts.skip(1).join('/'))) {
        throw const FormatException('Unmapped save directory');
      }
      for (final part in parts) {
        validateSaveSegment(part);
      }
      final lower = name.toLowerCase();
      final target = resolveSaveTarget(roots, name);
      if (!destinations.add(target.toLowerCase()) ||
          p.equals(target, roots.marker) ||
          !names.add(lower) ||
          directories.contains(lower) ||
          isUnsafeSaveExtension(lower)) {
        throw const FormatException('Unsafe save name');
      }
      for (var i = 1; i < parts.length; i++) {
        final directory = parts.take(i).join('/').toLowerCase();
        if (names.contains(directory)) {
          throw const FormatException('Conflicting save paths');
        }
        directories.add(directory);
      }
    }
  }

  static Future<SaveArchive?> read(SaveLocations roots) async {
    final files = await roots.listFiles();
    final registry = <String, Uint8List>{};
    final batch = switch (roots.store) {
      final WindowsSaveRegistry store => await store.readAll(
        roots.registry.values,
      ),
      _ => null,
    };
    var index = 0;
    for (final entry in roots.registry.entries) {
      final slot = entry.value;
      final value = batch == null
          ? await roots.store!.read(slot.key, slot.name)
          : batch[index++];
      if (value != null) {
        validateRegistryValue(value);
        registry[entry.key] = value;
      }
    }
    if (files.isEmpty && registry.isEmpty) return null;
    if (files.length + registry.length > maxSaveFiles) {
      throw const FormatException('Too many save entries');
    }
    final builder = BytesBuilder(copy: false);
    for (final name in [...files.keys, ...registry.keys]..sort()) {
      final file = files[name];
      if (file != null) await roots.paths.check(file.path);
      final label = utf8.encode(name);
      final length = file == null
          ? registry[name]!.length
          : await file.length();
      if (label.length > 4096 ||
          builder.length + label.length + length + 8 > maxSaveBytes) {
        throw const FormatException('Save snapshot too large');
      }
      final header = ByteData(8)
        ..setUint32(0, label.length)
        ..setUint32(4, length);
      builder
        ..add(header.buffer.asUint8List())
        ..add(label);
      if (file == null) {
        builder.add(registry[name]!);
        continue;
      }
      final before = builder.length;
      await for (final block in file.openRead(0, length)) {
        builder.add(block);
      }
      if (builder.length - before != length || await file.length() != length) {
        throw const SaveConflict();
      }
    }
    final result = unpack(builder.takeBytes(), files.length + registry.length);
    result.validate(roots);
    return result;
  }
}

String resolveSaveTarget(SaveLocations roots, String name) {
  final parts = name.split('/');
  final root = roots.files[parts.first]!.path;
  final target = p.joinAll([root, ...parts.skip(1)]);
  if (!p.isWithin(root, target) || roots.packaged.conflicts(target)) {
    throw const FormatException('Invalid save path');
  }
  return target;
}

Future<void> replaceSaves(
  SaveLocations roots,
  SaveArchive? old,
  SaveArchive incoming,
) async {
  incoming.validate(roots);
  await roots.paths.verify();
  await roots.paths.check(roots.marker);
  if ((await SaveArchive.read(roots))?.digest != old?.digest) {
    throw const SaveConflict();
  }
  final token = saveNonce();
  final staged = <String, File>{};
  final digests = <String, Digest>{};
  final files = SaveFileChanges();
  final changed = <String>[];
  final journal = File('${roots.marker}.restore');
  var ownsJournal = false;

  Future<void> finishCleanup() async {
    await roots.paths.verifyForCleanup();
    for (final file in staged.values) {
      await roots.paths.check(file.path);
      if (await file.exists()) await file.delete();
    }
    // Delete last. A missing volume or a failed rollback leaves the next
    // session blocked even if exact-file rules cannot see hidden backups.
    if (ownsJournal) {
      await roots.paths.check(journal.path);
      await journal.delete();
    }
  }

  try {
    for (final entry in incoming.items.entries) {
      if (roots.registry.containsKey(entry.key)) continue;
      final target = resolveSaveTarget(roots, entry.key);
      await roots.paths.check(target, createParents: true);
      final temp = File(saveScratch(target, token, 'part'));
      await roots.paths.check(temp.path);
      await temp.create(exclusive: true);
      staged[target] = temp;
      digests[target] = sha256.convert(entry.value);
      await temp.writeAsBytes(entry.value, flush: true);
    }
    await roots.paths.verify();
    await roots.paths.check(journal.path, createParents: true);
    try {
      await journal.create(exclusive: true);
    } on PathExistsException {
      throw const SaveRecoveryRequired();
    }
    ownsJournal = true;
    await journal.writeAsString(token, flush: true);
    await roots.paths.verify();
    if (old != null) {
      for (final name in old.items.keys) {
        if (roots.registry.containsKey(name)) continue;
        final target = resolveSaveTarget(roots, name);
        await roots.paths.check(target);
        final backup = saveScratch(target, token, 'previous');
        await roots.paths.check(backup);
        if (await File(backup).exists()) throw const SaveRecoveryRequired();
        final moved = await File(target).rename(backup);
        files.previous[target] = moved;
        // A save can change after the initial scan while downloads are
        // staged. Restore those exact bytes instead of discarding progress.
        if (await sha256.bind(moved.openRead()).single !=
            sha256.convert(old.items[name]!)) {
          throw const SaveConflict();
        }
      }
    }
    if (files.previous.isNotEmpty) await roots.paths.verify();
    for (final move in staged.entries) {
      await roots.paths.check(move.value.path);
      await roots.paths.check(move.key);
      if (await FileSystemEntity.type(move.key, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SaveConflict();
      }
      files.installed[await move.value.rename(move.key)] = digests[move.key]!;
    }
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
      changed.add(entry.key);
      await roots.store!.write(slot.key, slot.name, next);
    }
    await roots.paths.verify();
  } catch (_) {
    // A failed registry process may have committed its last write. Try every
    // rollback even if access to a different file or value has been revoked.
    var incomplete = !await files.undo(roots.paths);
    for (final name in changed.reversed) {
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
    await finishCleanup();
    rethrow;
  }
  await roots.paths.verifyForCleanup();
  for (final backup in files.previous.values) {
    await roots.paths.check(backup.path);
    await backup.delete();
  }
  await finishCleanup();
}
