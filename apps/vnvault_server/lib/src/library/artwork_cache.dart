import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../filesystem/random_token.dart';

/// Identifies PNG, JPEG, or WebP from leading magic bytes only.
/// Returns `null` for all other content including SVG, HTML, GIF, and XML.
String? detectImageMime(List<int> bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0d &&
      bytes[5] == 0x0a &&
      bytes[6] == 0x1a &&
      bytes[7] == 0x0a) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'image/jpeg';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

final class CachedArtwork {
  const CachedArtwork({
    required this.bytes,
    required this.mime,
    required this.sha256,
  });

  final Uint8List bytes;
  final String mime;
  final String sha256;
}

/// Bounded artwork cache backed by either a validated local directory or an
/// in-memory LRU map. Keys are SHA-256 digests of policy + canonical upstream
/// URI, never mutable entry IDs.
final class ArtworkCache {
  ArtworkCache({
    this.directory,
    this.maxBytes = 256 * 1024 * 1024,
  }) {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be positive');
    }
  }

  factory ArtworkCache.fromEnvironment(
    Map<String, String> env, {
    int maxBytes = 256 * 1024 * 1024,
  }) {
    final configured = env['ARTWORK_CACHE_DIR']?.trim();
    if (configured != null && configured.isNotEmpty) {
      if (!path.isAbsolute(configured)) {
        throw StateError('ARTWORK_CACHE_DIR must be an absolute path');
      }
      return ArtworkCache(directory: Directory(configured), maxBytes: maxBytes);
    }
    final digestCache = env['BUILD_DIGEST_CACHE']?.trim();
    if (digestCache != null && digestCache.isNotEmpty) {
      if (!path.isAbsolute(digestCache)) {
        throw StateError('BUILD_DIGEST_CACHE must be an absolute path');
      }
      return ArtworkCache(
        directory: Directory(path.join(path.dirname(digestCache), 'artwork')),
        maxBytes: maxBytes,
      );
    }
    return ArtworkCache(directory: null, maxBytes: maxBytes);
  }

  static final _validKey = RegExp(r'^[0-9a-f]{64}$');

  final Directory? directory;
  final int maxBytes;

  final _memory = <String, CachedArtwork>{};
  int _memoryBytes = 0;

  static String keyFor(Uri upstreamUri, {required bool standardOnly}) =>
      sha256
          .convert(utf8.encode('$standardOnly\n${upstreamUri.toString()}'))
          .toString();

  Future<CachedArtwork?> get(String key) async {
    if (!_validKey.hasMatch(key)) return null;
    final dir = directory;
    if (dir == null) {
      final hit = _memory.remove(key);
      if (hit == null) return null;
      final mime = detectImageMime(hit.bytes);
      if (mime == null) {
        _memoryBytes -= hit.bytes.length;
        return null;
      }
      _memory[key] = hit;
      return hit;
    }
    await _ensureDirectory(dir);
    final filePath = path.join(dir.path, key);
    final type = await FileSystemEntity.type(filePath, followLinks: false);
    if (type != FileSystemEntityType.file) return null;
    final file = File(filePath);
    final Uint8List bytes;
    try {
      final stat = await file.stat();
      if (stat.size <= 0 || stat.size > maxBytes) {
        try {
          await file.delete();
        } on FileSystemException {
          // Ignore concurrent removal.
        }
        return null;
      }
      bytes = await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
    if (bytes.isEmpty || bytes.length > maxBytes) {
      try {
        await file.delete();
      } on FileSystemException {
        // Ignore concurrent removal.
      }
      return null;
    }
    final mime = detectImageMime(bytes);
    if (mime == null) {
      try {
        await file.delete();
      } on FileSystemException {
        // Ignore concurrent removal.
      }
      return null;
    }
    return CachedArtwork(
      bytes: bytes,
      mime: mime,
      sha256: sha256.convert(bytes).toString(),
    );
  }

  Future<CachedArtwork?> put(String key, List<int> rawBytes) async {
    if (!_validKey.hasMatch(key)) {
      throw const FormatException('Invalid artwork cache key');
    }
    if (rawBytes.isEmpty || rawBytes.length > maxBytes) return null;
    final mime = detectImageMime(rawBytes);
    if (mime == null) return null;
    final bytes = Uint8List.fromList(rawBytes);
    final entry = CachedArtwork(
      bytes: bytes,
      mime: mime,
      sha256: sha256.convert(bytes).toString(),
    );
    final dir = directory;
    if (dir == null) {
      final existing = _memory.remove(key);
      if (existing != null) _memoryBytes -= existing.bytes.length;
      _memory[key] = entry;
      _memoryBytes += bytes.length;
      while (_memoryBytes > maxBytes && _memory.isNotEmpty) {
        final oldestKey = _memory.keys.first;
        final removed = _memory.remove(oldestKey)!;
        _memoryBytes -= removed.bytes.length;
      }
      return entry;
    }
    await _ensureDirectory(dir);
    final filePath = path.join(dir.path, key);
    final existingType = await FileSystemEntity.type(
      filePath,
      followLinks: false,
    );
    if (existingType != FileSystemEntityType.notFound &&
        existingType != FileSystemEntityType.file) {
      throw StateError('Unsafe artwork cache entry');
    }
    final temp = File(path.join(dir.path, '.tmp-${randomHexToken(16)}'));
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(filePath);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } on FileSystemException {
        // Best-effort cleanup of temp file.
      }
      rethrow;
    }
    await _evictDisk(dir, keepKey: key);
    return entry;
  }

  Future<void> _ensureDirectory(Directory dir) async {
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await dir.create(recursive: true);
      return;
    }
    if (type != FileSystemEntityType.directory) {
      throw StateError('Artwork cache directory must be a regular directory');
    }
  }

  Future<void> _evictDisk(Directory dir, {required String keepKey}) async {
    final entries = <({File file, String key, int size, DateTime modified})>[];
    var total = 0;
    await for (final entity in dir.list(followLinks: false)) {
      final name = path.basename(entity.path);
      if (!_validKey.hasMatch(name)) continue;
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type != FileSystemEntityType.file) continue;
      try {
        final file = File(entity.path);
        final stat = await file.stat();
        total += stat.size;
        entries.add((
          file: file,
          key: name,
          size: stat.size,
          modified: stat.modified,
        ));
      } on FileSystemException {
        // Skip files removed concurrently.
      }
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.modified.compareTo(b.modified));
    for (final entry in entries) {
      if (total <= maxBytes) break;
      if (entry.key == keepKey) continue;
      try {
        await entry.file.delete();
        total -= entry.size;
      } on FileSystemException {
        // Skip files removed concurrently.
      }
    }
  }
}
