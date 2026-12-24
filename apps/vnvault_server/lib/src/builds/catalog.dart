import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../generated/protocol.dart';
import 'patch.dart';
import 'paths.dart';

typedef _Stamp = ({int length, DateTime modified, DateTime changed});

Future<_Stamp> _stamp(File file) async {
  final stat = await file.stat();
  if (stat.type != FileSystemEntityType.file ||
      stat.size < 0 ||
      stat.size > maxBuildBytes) {
    throw const FileSystemException('File unavailable');
  }
  return (length: stat.size, modified: stat.modified, changed: stat.changed);
}

class BuildFile {
  BuildFile._(this.root, this.source, this.name, this.hash, this._snapshot);
  final String root, source, name, hash;
  final _Stamp _snapshot;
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
}

/// Keep only source references and hashes for unpacked files. Source changes
/// invalidate downloads until the client obtains a fresh manifest.
class BuildCatalog {
  BuildCatalog._(this._root);
  final Directory _root;
  static final _instances = <String, BuildCatalog>{};
  static BuildCatalog forRoot(Directory directory) => _instances.putIfAbsent(
    path.normalize(directory.absolute.path),
    () => BuildCatalog._(directory),
  );

  final _revisions = <String, BuildRevision>{};
  final _pending = <(int, String), Future<BuildRevision>>{};
  final _digests = <String, (_Stamp, String)>{};
  int _retainedFiles = 0;
  int _temporaryBytes = 0;

  BuildFile? lookup(String version, int index) {
    final revision = _revisions[version];
    if (revision == null || index < 0 || index >= revision.files.length) {
      return null;
    }
    return revision.files[index];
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
      final names = paths.keys.toList()..sort();
      final canonical = <String>{};
      final parents = <String>{};
      final files = <BuildFile>[];
      var total = 0;
      for (final name in names) {
        final lower = name.toLowerCase();
        if (!canonical.add(lower) || parents.contains(lower)) {
          throw const FormatException('Ambiguous file');
        }
        for (
          var i = lower.indexOf('/');
          i >= 0;
          i = lower.indexOf('/', i + 1)
        ) {
          final prefix = lower.substring(0, i);
          if (canonical.contains(prefix)) {
            throw const FormatException('Ambiguous directory');
          }
          parents.add(prefix);
        }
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
        final cached = _digests.remove(file.path);
        final hash = cached != null && cached.$1 == before
            ? cached.$2
            : (await sha256.bind(file.openRead()).single).toString();
        if (before != await _stamp(file)) {
          throw const FileSystemException('Library changed');
        }
        if (parent == root) {
          _digests[file.path] = (before, hash);
          if (_digests.length > maxFiles) _digests.remove(_digests.keys.first);
        }
        files.add(BuildFile._(parent, key, name, hash, before));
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
      final value = BuildRevision._(
        revision,
        manifest,
        List.unmodifiable(files),
        space,
      );
      final retired = <PatchWorkspace>[];
      void retire(String id) {
        final old = _revisions.remove(id)!;
        _temporaryBytes -= old._workspace.bytes;
        _retainedFiles -= old.files.length;
        retired.add(old._workspace);
      }

      if (_revisions.containsKey(revision)) retire(revision);
      _revisions[revision] = value;
      _retainedFiles += files.length;
      _temporaryBytes += space.bytes;
      while (_revisions.length > 64 ||
          _retainedFiles > maxFiles * 2 ||
          _temporaryBytes > maxPatchBytes * 2) {
        retire(_revisions.keys.first);
      }
      for (final old in retired) {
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
    for (final revision in _revisions.values) {
      await revision._workspace.dispose();
    }
    _revisions.clear();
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
