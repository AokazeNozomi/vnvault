import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../validation.dart';

const _saveDirNames = {'save', 'saves', 'savedata'};
final _releaseFolderPattern = RegExp(r'^release-[a-zA-Z0-9_-]+$');

bool isSavePath(String relative) {
  final lower = relative.toLowerCase();
  return lower.endsWith('.sav') || lower.split('/').any(_saveDirNames.contains);
}

class BuildPart {
  const BuildPart(this.name, this.size, this.hash);
  final String name;
  final int size;
  final String hash;
}

class BuildManifest {
  const BuildManifest(
    this.id,
    this.version,
    this.patch,
    this.executable,
    this.files,
    this.total,
  );
  final int id;
  final int total;
  final String version;
  final String patch;
  final String executable;
  final List<BuildPart> files;

  factory BuildManifest.parse(String raw) {
    if (raw.length > 32 * 1024 * 1024) {
      throw const FormatException('Manifest too large');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> || data['version'] != 1) {
      throw const FormatException('Invalid manifest');
    }
    final version = data.remove('build'),
        id = data['id'],
        patch = data['patch'],
        executable = data['executable'],
        rows = data['files'];
    if (version is! String ||
        !isSha256Hex(version) ||
        version != sha256.convert(utf8.encode(jsonEncode(data))).toString() ||
        id is! int ||
        id <= 0 ||
        patch is! String ||
        patch.isNotEmpty && !isPortableName(patch) ||
        executable is! String ||
        !isPortableName(executable) ||
        !executable.toLowerCase().endsWith('.exe') ||
        rows is! List<dynamic> ||
        rows.length > 100000) {
      throw const FormatException('Invalid build');
    }
    final files = <BuildPart>[];
    final names = <String>[];
    var total = 0;
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid entry');
      }
      final name = row['path'], size = row['size'], hash = row['sha256'];
      if (name is! String ||
          name.length > 2048 ||
          !name.split('/').every(isPortableName) ||
          isSavePath(name) ||
          size is! int ||
          size < 0 ||
          size > 1024 * 1024 * 1024 * 1024 - total ||
          hash is! String ||
          !isSha256Hex(hash)) {
        throw const FormatException('Unsafe file or invalid size');
      }
      names.add(name);
      files.add(BuildPart(name, size, hash));
      total += size;
    }
    if (hasCaseInsensitivePathCollision(names)) {
      throw const FormatException('Duplicate or ambiguous path');
    }
    if (!files.any((file) => file.name == executable)) {
      throw const FormatException('Missing executable');
    }
    return BuildManifest(id, version, patch, executable, files, total);
  }
}

class InstalledRevision {
  const InstalledRevision(this.folder, this.version, this.executable);
  final String folder;
  final String version;
  final String executable;

  factory InstalledRevision.parse(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid install record');
    }
    final folder = json['folder'],
        version = json['build'],
        exe = json['executable'];
    if (folder is! String ||
        !_releaseFolderPattern.hasMatch(folder) ||
        version is! String ||
        !isSha256Hex(version) ||
        exe is! String ||
        !isPortableName(exe) ||
        !exe.toLowerCase().endsWith('.exe')) {
      throw const FormatException('Unsafe install record');
    }
    return InstalledRevision(folder, version, exe);
  }

  Map<String, String> toJson() => {
    'folder': folder,
    'build': version,
    'executable': executable,
  };
}
