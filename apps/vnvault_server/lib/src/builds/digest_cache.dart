import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'paths.dart';

typedef DigestStamp = ({int length, DateTime modified, DateTime changed});

/// Best-effort persistent cache mapping library-relative POSIX file paths to
/// their exact filesystem metadata stamp and SHA-256 hex digest.
///
/// Corrupt, missing or unwritable cache files never prevent manifest creation.
final class BuildDigestCache {
  BuildDigestCache(this.file, {this.maxEntries = maxFiles});

  static const _schemaVersion = 1;

  final File file;
  final int maxEntries;

  Map<String, (DigestStamp, String)>? _pending;
  Future<void>? _active;

  Future<Map<String, (DigestStamp, String)>> load() async {
    try {
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file) {
        return {};
      }
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, dynamic> || raw['version'] != _schemaVersion) {
        return {};
      }
      final entries = raw['entries'];
      if (entries is! Map<String, dynamic>) {
        return {};
      }
      final result = <String, (DigestStamp, String)>{};
      for (final entry in entries.entries) {
        if (result.length >= maxEntries) break;
        final relative = entry.key;
        final value = entry.value;
        if (!portablePath(relative) || value is! Map<String, dynamic>) {
          continue;
        }
        final length = value['length'];
        final modified = value['modified'];
        final changed = value['changed'];
        final digest = value['sha256'];
        if (length is! int ||
            length < 0 ||
            length > maxBuildBytes ||
            modified is! int ||
            changed is! int ||
            digest is! String ||
            !isSha256Hex(digest)) {
          continue;
        }
        result[relative] = (
          (
            length: length,
            modified: DateTime.fromMicrosecondsSinceEpoch(
              modified,
              isUtc: true,
            ),
            changed: DateTime.fromMicrosecondsSinceEpoch(changed, isUtc: true),
          ),
          digest,
        );
      }
      return result;
    } on Object {
      return {};
    }
  }

  /// Coalesces concurrent updates so at most one atomic write runs at a time.
  void scheduleSave(Map<String, (DigestStamp, String)> snapshot) {
    _pending = Map<String, (DigestStamp, String)>.of(snapshot);
    _active ??= _drain();
  }

  Future<void> flush() async {
    while (_active != null) {
      await _active;
    }
  }

  Future<void> _drain() async {
    try {
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        await _writeAtomic(next);
      }
    } finally {
      _active = null;
    }
  }

  Future<void> _writeAtomic(Map<String, (DigestStamp, String)> snapshot) async {
    Directory? temp;
    File? staged;
    try {
      final parent = file.parent;
      await parent.create(recursive: true);
      final encodedEntries = <String, Map<String, Object>>{};
      final skip = snapshot.length > maxEntries
          ? snapshot.length - maxEntries
          : 0;
      var index = 0;
      for (final entry in snapshot.entries) {
        if (index++ < skip) continue;
        final stamp = entry.value.$1;
        encodedEntries[entry.key] = {
          'length': stamp.length,
          'modified': stamp.modified.toUtc().microsecondsSinceEpoch,
          'changed': stamp.changed.toUtc().microsecondsSinceEpoch,
          'sha256': entry.value.$2,
        };
      }
      final payload = jsonEncode({
        'version': _schemaVersion,
        'entries': encodedEntries,
      });
      temp = await parent.createTemp('.digests-');
      staged = File(path.join(temp.path, 'cache.json'));
      await staged.writeAsString(payload, flush: true);
      await staged.rename(file.path);
      staged = null;
    } on Object {
      // Cache persistence is strictly best-effort and must never fail builds.
    } finally {
      try {
        if (staged != null && await staged.exists()) await staged.delete();
        if (temp != null && await temp.exists()) await temp.delete();
      } on FileSystemException {
        // Ignore cleanup failures after a best-effort cache flush.
      }
    }
  }
}
