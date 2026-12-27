import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';
import 'archive_listing.dart';

Future<bool> hasZipEocd(String archive) async {
  const maxTail = 65557;
  final file = File(archive);
  final length = await file.length();
  if (length < 22) return false;
  final start = length > maxTail ? length - maxTail : 0;
  final handle = await file.open();
  try {
    await handle.setPosition(start);
    final tail = await handle.read(length - start);
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] == 0x50 &&
          tail[i + 1] == 0x4B &&
          tail[i + 2] == 0x05 &&
          tail[i + 3] == 0x06) {
        return true;
      }
    }
    return false;
  } finally {
    await handle.close();
  }
}

(Map<String, String>, int) unpackZip(
  String archive,
  String prefix,
  int remaining,
  int archiveBytes,
) {
  final maxBytes = ratioCap(archiveBytes, remaining);
  final input = InputFileStream(archive);
  final reader = File(archive).openSync();
  try {
    final files = <String, ZipFile>{};
    final seen = <String>{};
    final ranges = <({int start, int end})>[];
    var total = 0;
    for (final entry in ZipDirectory().headers(input, verify: true)) {
      final dir = entry.filename.endsWith('/');
      final name = dir
          ? entry.filename.substring(0, entry.filename.length - 1)
          : entry.filename;
      final mode = (entry.externalFileAttributes >> 16) & 0xf000;
      if (!isPortablePath(name) ||
          name.split('/').any(excludedFromBuild) ||
          mode != 0 && mode != (dir ? 0x4000 : 0x8000) ||
          (entry.generalPurposeBitFlag & 1) != 0 ||
          (entry.compressionMethod != 0 && entry.compressionMethod != 8) ||
          !seen.add(name.toLowerCase()) ||
          seen.length > maxArchiveEntries) {
        throw const FormatException('Unsafe ZIP entry');
      }
      final offset = entry.localHeaderOffset;
      if (offset < 0 || offset > archiveBytes - 30) {
        throw const FormatException('Unsafe ZIP entry offset');
      }
      reader.setPositionSync(offset);
      final localHeader = reader.readSync(30);
      if (localHeader.length != 30 ||
          localHeader[0] != 0x50 ||
          localHeader[1] != 0x4B ||
          localHeader[2] != 0x03 ||
          localHeader[3] != 0x04) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localFlags = localHeader[6] | (localHeader[7] << 8);
      final localMethod = localHeader[8] | (localHeader[9] << 8);
      if ((localFlags & 1) != 0) {
        throw const FormatException('Unsafe ZIP entry');
      }
      if (localMethod != entry.compressionMethod) {
        throw const FormatException('ZIP headers disagree');
      }
      final fnLen = localHeader[26] | (localHeader[27] << 8);
      final exLen = localHeader[28] | (localHeader[29] << 8);
      final headerBytes = 30 + fnLen + exLen;
      if (headerBytes > archiveBytes - offset) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localNameBytes = reader.readSync(fnLen);
      if (localNameBytes.length != fnLen) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localRawName = utf8.decode(localNameBytes, allowMalformed: false);
      final localNormalized = localRawName.endsWith('/')
          ? localRawName.substring(0, localRawName.length - 1)
          : localRawName;
      if (localNormalized != name) {
        throw const FormatException('ZIP headers disagree');
      }
      final compressed = entry.compressedSize;
      if (compressed < 0 || compressed > archiveBytes - offset - headerBytes) {
        throw const FormatException('Patch quota exceeded');
      }
      ranges.add((start: offset, end: offset + headerBytes + compressed));
      if (dir) continue;
      final length = entry.uncompressedSize;
      if (length < 0 ||
          length > maxBytes - total ||
          length > compressed * 500 + 1024 * 1024) {
        throw const FormatException('Patch quota exceeded');
      }
      total += length;
      final file = entry.file!;
      if (file.filename != name || file.uncompressedSize != length) {
        throw const FormatException('ZIP headers disagree');
      }
      files[name] = file;
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    for (var i = 1; i < ranges.length; i++) {
      if (ranges[i].start < ranges[i - 1].end) {
        throw const FormatException('Overlapping ZIP entries');
      }
    }
    final outputs = <String, String>{};
    for (final entry in files.entries) {
      final output = '$prefix-${outputs.length}';
      final sink = OutputFileStream(output);
      try {
        entry.value
          ..verify = true
          ..throwOnError = true
          ..decompress(sink);
      } finally {
        sink.closeSync();
      }
      outputs[entry.key] = output;
    }
    return (outputs, total);
  } finally {
    reader.closeSync();
    input.closeSync();
  }
}
