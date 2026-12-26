import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

enum SaveLocationError implements Exception {
  folder,
  manifest,
  registry,
  changed,
}

/// Per-installation choices. Never infer registry values or custom folders
/// from library metadata, and never send the manifest or its path to a host.
final class SaveLocations {
  const SaveLocations({
    this.path = '',
    this.title = '',
    this.folders = '',
    this.registry = '',
  });

  final String path, title, folders, registry;
  bool get automatic =>
      path.isEmpty && folders.isEmpty && registry.isEmpty && title.isEmpty;

  List<String> get extraDirectories {
    final entries = _lines(folders);
    if (entries.length > 32) throw SaveLocationError.folder;
    final seen = <String>{};
    for (final folder in entries) {
      if (folder.length > 512 ||
          folder
              .split('/')
              .any((part) => part.isEmpty || part == '.' || part == '..') ||
          !seen.add(folder.toLowerCase())) {
        throw SaveLocationError.folder;
      }
    }
    return entries;
  }

  Map<String, List<String>> get approvedValues {
    final entries = _lines(registry);
    if (entries.length > 16 || (registry.isNotEmpty && entries.isEmpty)) {
      throw SaveLocationError.registry;
    }
    final result = <String, List<String>>{};
    for (final row in entries) {
      final slash = row.lastIndexOf('/');
      if (slash <= 0 || slash == row.length - 1) {
        throw SaveLocationError.registry;
      }
      result
          .putIfAbsent(row.substring(0, slash), () => [])
          .add(row.substring(slash + 1));
    }
    return result;
  }

  static List<String> _lines(String input) => const LineSplitter()
      .convert(input)
      .map((row) => row.trim().replaceAll(r'\', '/'))
      .where((row) => row.isNotEmpty)
      .toList();
}

final class SaveReview {
  const SaveReview(this.locations, this.digest, this.patterns);
  const SaveReview.automatic() : this(const SaveLocations(), '', const []);
  final SaveLocations locations;
  final String digest;
  final List<String> patterns;
}

Future<Uint8List> readSaveManifest(String path, Directory? trustedMount) async {
  if (!p.isAbsolute(path) ||
      path.startsWith(r'\\') ||
      path.startsWith('//') ||
      p.split(path).contains('..')) {
    throw SaveLocationError.manifest;
  }
  try {
    var current = path;
    while (true) {
      if (trustedMount != null &&
          p.isWithin(trustedMount.path, path) &&
          p.equals(current, trustedMount.path)) {
        break;
      }
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type !=
          (current == path
              ? FileSystemEntityType.file
              : FileSystemEntityType.directory)) {
        throw SaveLocationError.manifest;
      }
      final parent = p.dirname(current);
      if (parent == current) break;
      current = parent;
    }
    const limit = 32 * 1024 * 1024;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in File(path).openRead(0, limit + 1)) {
      bytes.add(chunk);
    }
    if (bytes.length > limit) throw SaveLocationError.manifest;
    return bytes.takeBytes();
  } on FileSystemException {
    throw SaveLocationError.manifest;
  }
}
