import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import '../save_paths.dart';
import '../storage_paths.dart';

final buildHashPattern = RegExp(r'^[0-9a-f]{64}$');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);
const _saveDirNames = {'save', 'saves', 'savedata'};

bool isSavePath(String relative) {
  final lower = relative.toLowerCase();
  return lower.endsWith('.sav') || lower.split('/').any(_saveDirNames.contains);
}

bool isValidBuildName(String name) =>
    name.isNotEmpty &&
    name.length <= 255 &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !RegExp(r'[\x00-\x1f\\/:*?"<>|]').hasMatch(name) &&
    !_reserved.hasMatch(name);

class BuildPart {
  BuildPart(this.name, this.size, this.hash);
  final String name, hash;
  final int size;
}

class BuildManifest {
  BuildManifest(
    this.id,
    this.version,
    this.patch,
    this.executable,
    this.files,
    this.total,
  );
  final int id, total;
  final String version, patch, executable;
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
        !buildHashPattern.hasMatch(version) ||
        version != sha256.convert(utf8.encode(jsonEncode(data))).toString() ||
        id is! int ||
        id <= 0 ||
        patch is! String ||
        patch.isNotEmpty && !isValidBuildName(patch) ||
        executable is! String ||
        !isValidBuildName(executable) ||
        !executable.toLowerCase().endsWith('.exe') ||
        rows is! List<dynamic> ||
        rows.length > 100000) {
      throw const FormatException('Invalid build');
    }
    final files = <BuildPart>[];
    final paths = <String>{};
    final parents = <String>{};
    var total = 0;
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid entry');
      }
      final name = row['path'], size = row['size'], hash = row['sha256'];
      if (name is! String ||
          name.length > 2048 ||
          !name.split('/').every(isValidBuildName) ||
          isSavePath(name) ||
          size is! int ||
          size < 0 ||
          size > 1024 * 1024 * 1024 * 1024 - total ||
          hash is! String ||
          !buildHashPattern.hasMatch(hash)) {
        throw const FormatException('Unsafe file or invalid size');
      }
      final key = name.toLowerCase();
      if (!paths.add(key) || parents.contains(key)) {
        throw const FormatException('Duplicate path');
      }
      for (var i = key.indexOf('/'); i >= 0; i = key.indexOf('/', i + 1)) {
        final prefix = key.substring(0, i);
        if (paths.contains(prefix)) {
          throw const FormatException('Ambiguous directory');
        }
        parents.add(prefix);
      }
      files.add(BuildPart(name, size, hash));
      total += size;
    }
    if (!files.any((file) => file.name == executable)) {
      throw const FormatException('Missing executable');
    }
    return BuildManifest(id, version, patch, executable, files, total);
  }
}

class InstalledRevision {
  InstalledRevision(this.folder, this.version, this.executable);
  final String folder, version, executable;
  factory InstalledRevision.parse(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid install record');
    }
    final folder = json['folder'],
        version = json['build'],
        exe = json['executable'];
    if (folder is! String ||
        !RegExp(r'^release-[a-zA-Z0-9_-]+$').hasMatch(folder) ||
        version is! String ||
        !buildHashPattern.hasMatch(version) ||
        exe is! String ||
        !isValidBuildName(exe) ||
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

class InstallRollback {
  final files = SaveFileChanges();
  Directory? backup;
}

Stream<List<int>> readCheckedFile(File file, void Function() check) =>
    file.openRead().map((chunk) {
      check();
      return chunk;
    });

Future<bool> isVerifiedPart(
  File file,
  BuildPart part,
  void Function() check,
) async {
  if (!await file.exists() || await file.length() != part.size) return false;
  return (await sha256.bind(readCheckedFile(file, check)).single).toString() ==
      part.hash;
}

Future<void> copyInstallFile(
  Directory root,
  StoragePaths paths,
  File file,
  File target,
  void Function() check,
) async {
  await guardInstallPath(root, paths, file.parent, file.path);
  await guardInstallPath(root, paths, target.parent, target.path);
  final output = target.openWrite();
  try {
    await output.addStream(readCheckedFile(file, check));
  } finally {
    await output.close();
  }
}

Future<bool> guardInstallPath(
  Directory root,
  StoragePaths paths,
  Directory base,
  String target, {
  bool reuse = false,
  bool createParents = false,
}) async {
  if (!paths.contains(root.path) ||
      !path.isWithin(root.path, target) ||
      !path.isWithin(base.path, target)) {
    throw const FormatException('Unsafe install path');
  }
  return paths.check(
    target,
    reuseBelow: reuse ? base.path : null,
    createParents: createParents,
  );
}

File receiptFileFor(Directory game, InstalledRevision revision) =>
    File(path.join(game.path, revision.folder, '.vnvault-manifest.json'));

Future<BuildManifest> readInstallReceipt(
  Directory root,
  StoragePaths paths,
  Directory game,
  InstalledRevision revision,
  int id,
) async {
  final receipt = receiptFileFor(game, revision);
  await guardInstallPath(root, paths, game, receipt.path);
  if (await receipt.length() > 32 * 1024 * 1024) {
    throw const FormatException('Invalid install receipt');
  }
  final manifest = BuildManifest.parse(await receipt.readAsString());
  if (manifest.id != id ||
      revision.version != manifest.version ||
      revision.executable != manifest.executable) {
    throw const FormatException('Receipt does not match installation');
  }
  return manifest;
}
