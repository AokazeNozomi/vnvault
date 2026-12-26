import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../generated/protocol.dart';
import 'digest_cache.dart';
import 'patch.dart';
import 'paths.dart';
import 'safe_fs.dart';

Future<DigestStamp> _stamp(File file) async {
  final stat = await file.stat();
  if (stat.type != FileSystemEntityType.file ||
      stat.size < 0 ||
      stat.size > maxBuildBytes) {
    throw const FileSystemException('File unavailable');
  }
  return (
    length: stat.size,
    modified: stat.modified.toUtc(),
    changed: stat.changed.toUtc(),
  );
}

class BuildFile {
  BuildFile._(this.root, this.source, this.name, this.hash, this._snapshot);
  final String root, source, name, hash;
  final DigestStamp _snapshot;
  int get size => _snapshot.length;

  Future<File> checked() async {
    final file = File(
      await checkedPath(root, source, FileSystemEntityType.file),
    );
    if (await _stamp(file) != _snapshot) {
      throw const FileSystemException('Build changed');
    }
    return file;
  }

  Map<String, Object> toJson() => {'path': name, 'size': size, 'sha256': hash};
}

class BuildRevision {
  BuildRevision._(this.id, this.json, this.files, this._workspace);
  final String id, json;
  final List<BuildFile> files;
  final PatchWorkspace _workspace;

  /// A matching manifest identifies identical output. Direct files also
  /// need fresh metadata so that BuildFile.checked() accepts the new scan.
  Future<bool> _sameSources(String root, List<BuildFile> next) async {
    for (var i = 0; i < files.length; i++) {
      final a = files[i], b = next[i];
      if (a.root != root && b.root != root) {
        try {
          await a.checked();
        } on FileSystemException {
          // A temporary-file cleaner may have removed cached outputs.
          return false;
        }
        continue;
      }
      if (a.root != b.root ||
          a.source != b.source ||
          a._snapshot != b._snapshot) {
        return false;
      }
    }
    return true;
  }
}

/// Keep only source references and hashes for unpacked files. Source changes
/// invalidate downloads until the client obtains a fresh manifest.
class BuildCatalog {
  BuildCatalog._(this._root, File? digestCacheFile)
    : _digestCache = digestCacheFile == null
          ? null
          : BuildDigestCache(digestCacheFile);
  final Directory _root;
  static final _instances = <String, BuildCatalog>{};
  static BuildCatalog forRoot(Directory directory, {File? digestCacheFile}) {
    final key = path.normalize(directory.absolute.path);
    final existing = _instances[key];
    if (existing != null) {
      if (digestCacheFile != null && existing._digestCache == null) {
        existing._digestCache = BuildDigestCache(digestCacheFile);
        existing._loadFuture = null;
      }
      return existing;
    }
    return _instances[key] = BuildCatalog._(directory, digestCacheFile);
  }

  BuildDigestCache? _digestCache;
  Future<void>? _loadFuture;
  final _revisions = <String, BuildRevision>{};
  final _pending = <(int, String), Future<BuildRevision>>{};
  final _digests = <String, (DigestStamp, String)>{};
  final _readers = <PatchWorkspace, int>{};
  final _retired = <PatchWorkspace>{};
  int _retainedFiles = 0;
  int _temporaryBytes = 0;

  Future<void> _ensureDigestsLoaded() {
    final cache = _digestCache;
    if (cache == null) return Future.value();
    return _loadFuture ??= () async {
      final loaded = await cache.load();
      for (final entry in loaded.entries) {
        _digests.putIfAbsent(entry.key, () => entry.value);
        if (_digests.length > maxFiles) {
          _digests.remove(_digests.keys.first);
        }
      }
    }();
  }

  Future<void> flushDigestCache() async {
    await _digestCache?.flush();
  }

  /// Acquire before validating a file. Eviction stops further requests but
  /// generated files must survive until the last existing response closes.
  ({BuildFile file, Future<void> Function()? release})? acquire(
    String version,
    int index,
  ) {
    final revision = _revisions[version];
    if (revision == null || index < 0 || index >= revision.files.length) {
      return null;
    }
    final file = revision.files[index];
    final workspace = revision._workspace;
    if (workspace.directory?.path != file.root) {
      return (file: file, release: null);
    }
    _readers.update(workspace, (count) => count + 1, ifAbsent: () => 1);
    return (file: file, release: () => _release(workspace));
  }

  Future<void> _release(PatchWorkspace workspace) async {
    final count = _readers[workspace]!;
    if (count > 1) {
      _readers[workspace] = count - 1;
      return;
    }
    _readers.remove(workspace);
    if (_retired.remove(workspace)) {
      _temporaryBytes -= workspace.bytes;
      await workspace.dispose();
    }
  }

  String? _nextEvictionKey(String keepId) {
    String? oldestOther;
    for (final entry in _revisions.entries) {
      if (entry.key == keepId) continue;
      oldestOther ??= entry.key;
      if (!_readers.containsKey(entry.value._workspace)) {
        return entry.key;
      }
    }
    return oldestOther;
  }

  void _retire(String id, List<PatchWorkspace> cleanup) {
    final old = _revisions.remove(id)!;
    _retainedFiles -= old.files.length;
    final workspace = old._workspace;
    if (_readers.containsKey(workspace)) {
      _retired.add(workspace);
    } else {
      _temporaryBytes -= workspace.bytes;
      cleanup.add(workspace);
    }
  }

  Future<List<String>> patches(LibraryEntry entry) async {
    final root = await _root.resolveSymbolicLinks();
    final folder = 'Patches/${entry.folder}';
    final available = <String>[];
    try {
      final container = await checkedPath(
        root,
        folder,
        FileSystemEntityType.directory,
      );
      await for (final child in Directory(container).list(followLinks: false)) {
        final name = path.basename(child.path);
        if (portableName(name) &&
            (child is Directory &&
                    !PatchPlan.isRecipe(name) &&
                    !PatchPlan.isArchive(name) ||
                child is File &&
                    (PatchPlan.isArchive(name) || PatchPlan.isRecipe(name)))) {
          available.add(name);
        }
      }
    } on FileSystemException {
      return [];
    }
    return available..sort();
  }

  Future<BuildRevision> prepare(LibraryEntry entry, String patch) {
    final key = (entry.id!, patch);
    if (_pending.containsKey(key)) return _pending[key]!;
    if (_pending.length >= 4) throw StateError('Build queue full');
    return _pending[key] = _generate(entry, patch).whenComplete(() {
      _pending.remove(key);
    });
  }

  Future<Map<String, File>> _scan(String root, String folder) async {
    final result = <String, File>{};
    final begin = await checkedPath(
      root,
      folder,
      FileSystemEntityType.directory,
    );
    final dirs = [Directory(begin)];
    while (dirs.isNotEmpty) {
      final current = dirs.removeLast();
      await for (final item in current.list(followLinks: false)) {
        final name = path.basename(item.path);
        if (excludedFromBuild(name)) continue;
        if (!portableName(name) || item is Link) {
          throw const FormatException('Unsafe file');
        }
        if (item is Directory) {
          dirs.add(item);
        } else if (item is File) {
          final key = path
              .split(path.relative(item.path, from: begin))
              .join('/');
          if (result.length >= maxFiles || !portablePath(key)) {
            throw const FormatException('Invalid file count or path');
          }
          result[key] = item;
        }
      }
    }
    return result;
  }

  Future<BuildRevision> _generate(LibraryEntry entry, String patch) async {
    final space = PatchWorkspace();
    try {
      final root = await _root.resolveSymbolicLinks();
      final base = await _scan(root, entry.folder);
      if (!base.containsKey(entry.executable)) {
        throw const FormatException('Missing game executable');
      }
      final paths = {...base};
      if (patch.isNotEmpty) {
        final available = (await patches(entry)).toSet();
        if (!portableName(patch) || !available.contains(patch)) {
          throw const FormatException('Unknown patch');
        }
        final folder = 'Patches/${entry.folder}';
        final plan = await PatchPlan.load(root, folder, patch);
        await plan.verify(root, entry.folder, base);
        for (final layer in plan.layers) {
          if (!available.contains(layer)) {
            throw const FormatException('Unknown patch layer');
          }
          final source = '$folder/$layer';
          final files = PatchPlan.isArchive(layer)
              ? await space.extract(
                  await checkedPath(root, source, FileSystemEntityType.file),
                )
              : await _scan(root, source);
          if (files.isEmpty) throw const FormatException('Empty patch');
          final targets = <String>{};
          for (final item in files.entries) {
            final delta = item.key.toLowerCase().endsWith('.xdelta');
            final target = delta
                ? item.key.substring(0, item.key.length - 7)
                : item.key;
            if (!targets.add(target.toLowerCase())) {
              throw const FormatException('Ambiguous patch');
            }
            if (delta) {
              final original = paths[target];
              if (original == null) {
                throw const FormatException('Delta requires a base file');
              }
              paths[target] = await space.applyDelta(
                await _checkedSource(root, space, original),
                await _checkedSource(root, space, item.value),
              );
            } else {
              paths[target] = item.value;
            }
          }
          if (paths.length > maxFiles) {
            throw const FormatException('Too many files');
          }
        }
      }
      await _ensureDigestsLoaded();
      final names = paths.keys.toList()..sort();
      validateNoCaseCollisions(names);
      final files = <BuildFile>[];
      var total = 0;
      var digestsChanged = false;
      for (final name in names) {
        final source = paths[name]!;
        final parent = path.isWithin(root, source.path)
            ? root
            : space.directory!.path;
        final key = path
            .split(path.relative(source.path, from: parent))
            .join('/');
        final file = File(
          await checkedPath(parent, key, FileSystemEntityType.file),
        );
        final before = await _stamp(file);
        total += before.length;
        if (total > maxBuildBytes) {
          throw const FormatException('Build too large');
        }
        final cached = parent == root ? _digests.remove(key) : null;
        final hit = cached != null && cached.$1 == before;
        final hash = hit
            ? cached.$2
            : (await sha256.bind(file.openRead()).single).toString();
        if (before != await _stamp(file)) {
          throw const FileSystemException('Library changed');
        }
        if (parent == root) {
          _digests[key] = (before, hash);
          if (!hit) digestsChanged = true;
          if (_digests.length > maxFiles) _digests.remove(_digests.keys.first);
        }
        files.add(BuildFile._(parent, key, name, hash, before));
      }
      if (digestsChanged) {
        _digestCache?.scheduleSave(_digests);
      }
      final body = <String, Object>{
        'version': 1,
        'id': entry.id!,
        'patch': patch,
        'executable': entry.executable,
        'files': files.map((f) => f.toJson()).toList(),
      };
      final revision = sha256.convert(utf8.encode(jsonEncode(body))).toString();
      final manifest = jsonEncode({...body, 'build': revision});
      if (utf8.encode(manifest).length > 32 * 1024 * 1024) {
        throw const FormatException('Manifest too large');
      }
      // A second client requesting this revision must not tear down the
      // first client's generated files between range validation and read.
      final existing = _revisions[revision];
      if (existing != null &&
          await existing._sameSources(root, files) &&
          identical(_revisions[revision], existing)) {
        _revisions.remove(revision);
        _revisions[revision] = existing;
        await space.dispose();
        return existing;
      }
      // A retired workspace still uses disk until its readers finish.
      // Refuse an over-budget build before removing any cached revision.
      final inUse = _readers.keys.fold<int>(0, (n, w) => n + w.bytes);
      if (inUse + space.bytes > maxPatchBytes * 2) {
        throw StateError('Patch workspace busy');
      }
      final value = BuildRevision._(
        revision,
        manifest,
        List.unmodifiable(files),
        space,
      );
      final cleanup = <PatchWorkspace>[];
      if (_revisions.containsKey(revision)) _retire(revision, cleanup);
      _revisions[revision] = value;
      _retainedFiles += files.length;
      _temporaryBytes += space.bytes;
      while (_revisions.length > 64 ||
          _retainedFiles > maxFiles * 2 ||
          _temporaryBytes > maxPatchBytes * 2) {
        final victim = _nextEvictionKey(revision);
        if (victim == null) break;
        _retire(victim, cleanup);
      }
      for (final old in cleanup) {
        await old.dispose();
      }
      return value;
    } on Object {
      await space.dispose();
      throw StateError('Unavailable build');
    }
  }

  Future<void> dispose() async {
    _instances.remove(path.normalize(_root.absolute.path));
    await _digestCache?.flush();
    final cleanup = <PatchWorkspace>[];
    for (final id in _revisions.keys.toList()) {
      _retire(id, cleanup);
    }
    for (final workspace in cleanup) {
      await workspace.dispose();
    }
  }
}

Future<File> _checkedSource(
  String root,
  PatchWorkspace space,
  File file,
) async {
  final parent = path.isWithin(root, file.path) ? root : space.directory!.path;
  final relative = path.split(path.relative(file.path, from: parent)).join('/');
  return File(await checkedPath(parent, relative, FileSystemEntityType.file));
}
