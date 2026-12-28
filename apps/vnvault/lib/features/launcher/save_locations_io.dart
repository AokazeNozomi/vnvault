import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'save_locations.dart';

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
