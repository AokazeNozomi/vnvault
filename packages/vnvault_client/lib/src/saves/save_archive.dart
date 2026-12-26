import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../validation.dart';
import 'ludusavi_rules.dart';
import 'save_registry.dart';

const maxSaveBytes = 32 * 1024 * 1024;
const saveChunkSize = 8192;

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
    if (!isSha256Hex(id) ||
        !isSha256Hex(digest) ||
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

/// Each entry is a big-endian pair of uint32 lengths followed by UTF-8 name
/// and raw bytes. The encoded directory is a configured label, never an OS path.
class SaveArchive {
  SaveArchive(this.data, this.items);
  final Uint8List data;
  final Map<String, Uint8List> items;
  late final String digest = sha256.convert(data).toString();

  /// Encodes [rawItems] directly into wire format without reparsing.
  factory SaveArchive.encode(Map<String, Uint8List> rawItems) {
    if (rawItems.length > maxSaveFiles) {
      throw const FormatException('Too many save entries');
    }
    final sortedNames = rawItems.keys.toList()..sort();
    final builder = BytesBuilder(copy: false);
    final items = <String, Uint8List>{};
    for (final name in sortedNames) {
      final label = utf8.encode(name);
      final bytes = rawItems[name]!;
      if (label.length > 4096 ||
          builder.length + label.length + bytes.length + 8 > maxSaveBytes) {
        throw const FormatException('Save snapshot too large');
      }
      final header = ByteData(8)
        ..setUint32(0, label.length)
        ..setUint32(4, bytes.length);
      builder
        ..add(header.buffer.asUint8List())
        ..add(label)
        ..add(bytes);
      items[name] = bytes;
    }
    return SaveArchive(builder.takeBytes(), Map.unmodifiable(items));
  }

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
    return SaveArchive(data, Map.unmodifiable(items));
  }

  void validate({
    required Map<String, SaveFileRule> files,
    required Map<String, RegistrySlot> registry,
    Map<String, bool> exactDirectories = const {},
    void Function(String name)? validateTarget,
    bool Function(String name)? isUnsafeExtension,
  }) {
    final fileNames = <String>[];
    for (final name in items.keys) {
      if (registry.containsKey(name)) {
        validateRegistryValue(items[name]!);
        continue;
      }
      final parts = name.split('/');
      if (parts.length < 2 || parts.length > 32) {
        throw const FormatException('Unmapped save directory');
      }
      final label = parts.first;
      final rule = files[label];
      if (rule == null ||
          !rule.matches(
            parts.skip(1).join('/'),
            exactIsDirectory: exactDirectories[label],
          )) {
        throw const FormatException('Unmapped save directory');
      }
      for (final part in parts) {
        validateSaveSegment(part);
      }
      if (isUnsafeExtension?.call(name) ?? false) {
        throw const FormatException('Unsafe save name');
      }
      validateTarget?.call(name);
      fileNames.add(name);
    }
    if (hasCaseInsensitivePathCollision(fileNames)) {
      throw const FormatException('Conflicting save paths');
    }
  }
}
