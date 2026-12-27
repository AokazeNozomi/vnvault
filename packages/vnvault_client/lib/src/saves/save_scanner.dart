import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../save_paths.dart';
import '../storage_paths.dart';
import 'ludusavi_rules.dart';
import 'save_archive.dart';
import 'save_registry.dart';

Map<String, String> windowsSaveRoots(
  String? prefix,
  String wineUser,
  String? windowsProfile,
) {
  validateSaveSegment(wineUser);
  if (windowsProfile != null &&
      (prefix != null || !p.isAbsolute(windowsProfile))) {
    throw ArgumentError('Expected one absolute Windows profile');
  }
  final native = prefix == null && windowsProfile == null;
  if (native && !Platform.isWindows) return {};
  final home =
      windowsProfile ??
      (prefix == null
          ? Platform.environment['USERPROFILE']
          : p.join(p.absolute(prefix), 'drive_c', 'users', wineUser));
  if (home == null) return {};
  return {
    'winAppData':
        (native ? Platform.environment['APPDATA'] : null) ??
        p.join(home, 'AppData', 'Roaming'),
    'winLocalAppData':
        (native ? Platform.environment['LOCALAPPDATA'] : null) ??
        p.join(home, 'AppData', 'Local'),
    'winLocalAppDataLow': p.join(home, 'AppData', 'LocalLow'),
    'winDocuments': p.join(home, 'Documents'),
  };
}

/// Parse a trusted manifest for one exact title. Files must be under the
/// installation or a named Windows profile directory. Registry access also
/// requires a local allowlist of exact keys and named values.
LudusaviRules ludusaviRules(
  String manifest,
  String title,
  String gameDirectory, {
  String? prefix,
  String? windowsProfile,
  String wineUser = 'steamuser',
  Map<String, List<String>> registryValues = const {},
  SaveRegistry? registryStore,
  bool allowWindowsProfile = true,
}) {
  final gamePath = p.normalize(p.absolute(gameDirectory));
  final os = prefix != null || windowsProfile != null || Platform.isWindows
      ? 'windows'
      : 'linux';
  final anchors = {
    'base': gamePath,
    ...windowsSaveRoots(prefix, wineUser, windowsProfile),
  };
  final allowNativeRegistry = prefix == null && Platform.isWindows;
  if (registryValues.isNotEmpty &&
      allowWindowsProfile &&
      windowsProfile == null &&
      allowNativeRegistry &&
      registryStore == null) {
    throw ArgumentError(
      'Pass WindowsSaveRegistry as registryStore when enabling Windows registry saves',
    );
  }
  return ParsedLudusaviRules.parse(
    manifest,
    title,
    gamePath,
    os: os,
    anchors: anchors,
    windowsProfile: windowsProfile,
    registryValues: registryValues,
    registryStore: registryStore,
    allowWindowsProfile: allowWindowsProfile,
    allowNativeRegistry: allowNativeRegistry,
  );
}

Stream<FileSystemEntity> scanSaveRule(
  SaveFileRule rule,
  StoragePaths paths, {
  void Function(bool isDirectory)? onExactKind,
}) async* {
  final start = rule.exact == null ? rule.path : p.join(rule.path, rule.exact);
  await paths.check(start);
  final type = await FileSystemEntity.type(start, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type == FileSystemEntityType.file && rule.exact != null) {
    onExactKind?.call(false);
    yield File(start);
    return;
  }
  if (type != FileSystemEntityType.directory) {
    throw const FormatException('Invalid save directory');
  }
  if (rule.exact != null) onExactKind?.call(true);
  final queue = [(Directory(start), 1)];
  var count = 0;
  while (queue.isNotEmpty) {
    final (directory, level) = queue.removeLast();
    await paths.check(directory.path);
    await for (final item in directory.list(followLinks: false)) {
      if (++count > 20000) {
        throw const FormatException('Save scan limit exceeded');
      }
      if (item is Directory) {
        if (level < rule.depth) {
          queue.add((item, level + 1));
        } else if (level == 31) {
          throw const FormatException('Excessive save nesting');
        }
        continue;
      }
      if (item is File && isSaveStagingFile(p.basename(item.path))) continue;
      final relative = p
          .split(p.relative(item.path, from: rule.path))
          .join('/');
      if (rule.matches(
        relative,
        exactIsDirectory: rule.exact == null ? null : true,
      )) {
        yield item;
      }
    }
  }
}

class SaveLocations {
  SaveLocations(
    this.files,
    this.registry,
    this.store,
    this.marker,
    this.packaged,
    this.paths,
  );

  final Map<String, SaveFileRule> files;
  final Map<String, RegistrySlot> registry;
  final SaveRegistry? store;
  final String marker;
  final PackagedFiles packaged;
  final StoragePaths paths;
  final _exactDirectories = <String, bool>{};

  Future<void> resolveExactKinds() async {
    for (final entry in files.entries) {
      final exact = entry.value.exact;
      if (exact == null) continue;
      final start = p.join(entry.value.path, exact);
      await paths.check(start);
      final type = await FileSystemEntity.type(start, followLinks: false);
      if (type == FileSystemEntityType.file) {
        _exactDirectories[entry.key] = false;
      } else if (type == FileSystemEntityType.directory) {
        _exactDirectories[entry.key] = true;
      } else if (type == FileSystemEntityType.notFound) {
        _exactDirectories.remove(entry.key);
      } else {
        throw const FormatException('Invalid save directory');
      }
    }
  }

  Future<Map<String, File>> listFiles() async {
    final selected = <String, File>{};
    final seen = <String>{};
    for (final root in files.entries) {
      await for (final file in scanSaveRule(
        root.value,
        paths,
        onExactKind: (isDir) => _exactDirectories[root.key] = isDir,
      )) {
        if (file is! File) {
          throw const FormatException('Linked or invalid save file');
        }
        final canonical = p.canonicalize(file.path);
        if (packaged.conflicts(file.path) || !seen.add(canonical)) continue;
        final relative = p
            .split(p.relative(file.path, from: root.value.path))
            .join('/');
        selected['${root.key}/$relative'] = file;
        if (selected.length > maxSaveFiles) {
          throw const FormatException('Too many save files');
        }
      }
    }
    return selected;
  }

  String resolveTarget(String name) {
    final parts = name.split('/');
    final root = files[parts.first]!.path;
    final target = p.joinAll([root, ...parts.skip(1)]);
    if (!p.isWithin(root, target) || packaged.conflicts(target)) {
      throw const FormatException('Invalid save path');
    }
    return target;
  }

  void validateArchive(SaveArchive archive) {
    final destinations = <String>{};
    archive.validate(
      files: files,
      registry: registry,
      exactDirectories: _exactDirectories,
      isUnsafeExtension: isUnsafeSaveExtension,
      validateTarget: (name) {
        final target = resolveTarget(name);
        if (!destinations.add(target.toLowerCase()) ||
            p.equals(target, marker)) {
          throw const FormatException('Unsafe save name');
        }
      },
    );
  }
}

Future<SaveArchive?> readSaveArchive(SaveLocations roots) async {
  final files = await roots.listFiles();
  final registry = <String, Uint8List>{};
  final batch = switch (roots.store) {
    final BatchSaveRegistry store => await store.readAll(roots.registry.values),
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
  final items = <String, Uint8List>{...registry};
  var totalBytes = 0;
  for (final entry in registry.entries) {
    totalBytes += utf8.encode(entry.key).length + entry.value.length + 8;
  }
  for (final name in files.keys.toList()..sort()) {
    final file = files[name]!;
    await roots.paths.check(file.path);
    final length = await file.length();
    final nameBytes = utf8.encode(name).length;
    if (totalBytes + nameBytes + length + 8 > maxSaveBytes) {
      throw const FormatException('Save snapshot too large');
    }
    final content = BytesBuilder(copy: false);
    await for (final block in file.openRead(0, length)) {
      content.add(block);
    }
    final data = content.takeBytes();
    if (data.length != length || await file.length() != length) {
      throw const SaveConflict();
    }
    totalBytes += nameBytes + length + 8;
    items[name] = data;
  }
  final result = SaveArchive.encode(items);
  roots.validateArchive(result);
  return result;
}
