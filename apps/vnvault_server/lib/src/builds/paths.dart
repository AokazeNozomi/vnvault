import 'package:vnvault_client/validation.dart';

const maxFiles = 100000;
const maxBuildBytes = 1024 * 1024 * 1024 * 1024;
const maxPatchBytes = 8 * 1024 * 1024 * 1024;
const maxGamePromotionBytes = 32 * 1024 * 1024 * 1024;

const patchArchiveExtensions = {'.zip', '.7z', '.rar', '.exe'};
const patchRecipeExtension = '.vvpatch';

const excludedFolderNames = {
  'savedata',
  'saves',
  'patches',
  'save',
  'logs',
  'userdata',
  'steamapps',
  'steam_internal',
  'compatdata',
};

const _excludedSuffixes = {'.sav', '.log', '.dmp', '.pem', '.key'};

bool portableName(String name) => isPortableName(name);

bool portablePath(String value) =>
    value.length <= 2048 && value.split('/').every(portableName);

bool isValidPatchDirectoryName(String name) {
  if (!portableName(name)) return false;
  final lower = name.toLowerCase();
  if (lower.endsWith(patchRecipeExtension)) return false;
  return patchArchiveExtensions.every((suffix) => !lower.endsWith(suffix));
}

bool excludedFromBuild(String name) {
  final key = name.toLowerCase();
  return name.startsWith('.') ||
      excludedFolderNames.contains(key) ||
      _excludedSuffixes.any(key.endsWith);
}

void validateNoCaseCollisions(Iterable<String> paths) {
  if (hasCaseInsensitivePathCollision(paths)) {
    throw const FormatException('Ambiguous archive entry');
  }
}
