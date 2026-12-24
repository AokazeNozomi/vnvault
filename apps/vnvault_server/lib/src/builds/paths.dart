import 'dart:io';

import 'package:path/path.dart' as path;

const maxFiles = 100000;
const maxBuildBytes = 1024 * 1024 * 1024 * 1024;
const maxPatchBytes = 8 * 1024 * 1024 * 1024;

final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);
final _unsafe = RegExp(r'[\x00-\x1f\\:*?"<>|]');

bool portableName(String name) =>
    name.isNotEmpty &&
    name.length <= 255 &&
    !name.contains('/') &&
    !_unsafe.hasMatch(name) &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !_reserved.hasMatch(name);

bool portablePath(String value) =>
    value.length <= 2048 && value.split('/').every(portableName);

bool excludedFromBuild(String name) {
  final key = name.toLowerCase();
  return name.startsWith('.') ||
      const {
        'savedata',
        'saves',
        'patches',
        'save',
        'logs',
        'userdata',
        'steamapps',
        'steam_internal',
        'compatdata',
      }.contains(key) ||
      key.endsWith('.sav') ||
      key.endsWith('.log') ||
      key.endsWith('.dmp') ||
      key.endsWith('.pem') ||
      key.endsWith('.key');
}

/// Both the library root and temporary cache are controlled by the operator.
/// Reject link traversal even when a link points back into the same root.
Future<String> checkedPath(
  String root,
  String relative,
  FileSystemEntityType type,
) async {
  if (!portablePath(relative)) {
    throw const FormatException('Invalid library path');
  }
  final candidate = path.joinAll([root, ...relative.split('/')]);
  if (await FileSystemEntity.type(candidate, followLinks: false) != type) {
    throw const FileSystemException('Unavailable library entry');
  }
  final resolved = await File(candidate).resolveSymbolicLinks();
  if (!path.isWithin(root, resolved) || !path.equals(resolved, candidate)) {
    throw const FileSystemException('Invalid library entry');
  }
  return resolved;
}
