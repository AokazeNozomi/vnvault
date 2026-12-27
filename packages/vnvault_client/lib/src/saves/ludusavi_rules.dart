import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../../validation.dart';
import 'save_registry.dart';

const maxSaveFiles = 4096;

final _wildcardPattern = RegExp(r'[*?]');
final _forbiddenGlobChars = RegExp(r'[{}\[\]]');
final _registryKeySegment = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9 ._()-]{0,99}$');
final _registryValueName = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9 _-]{0,63}$');
const _blockedRegistrySegments = {
  'microsoft',
  'windows',
  'classes',
  'policies',
  'wow6432node',
  'clients',
  'registeredapplications',
  'environment',
  'run',
  'runonce',
  'startup',
  'appdatalow',
  'odbc',
};

String saveRuleKey(String path) =>
    sha256.convert(utf8.encode(path)).toString().substring(0, 24);

bool isValidSaveSegment(String name) => isPortableName(name, maxLength: 200);

void validateSaveSegment(String name) {
  if (!isValidSaveSegment(name)) {
    throw const FormatException('Unsafe save path');
  }
}

/// Restricted rules for one installation. When supplied, these replace the
/// broad automatic save-directory guesses. Explicit extra directories remain.
sealed class LudusaviRules {
  const LudusaviRules._({
    required this.game,
    required this.windowsProfile,
    required this.filePatterns,
  });

  final String game;
  final String? windowsProfile;

  /// The exact supported entries from the manifest, for approval before sync.
  final List<String> filePatterns;

  int get fileRuleCount;
  int get registryValueCount;
}

/// Internal parsed rule set carrying filesystem and registry rule details.
///
/// Kept out of the public `package:vnvault_client/saves.dart` barrel so
/// [SaveFileRule] and [RegistrySlot] remain internal implementation details.
final class ParsedLudusaviRules extends LudusaviRules {
  const ParsedLudusaviRules({
    required super.game,
    required super.windowsProfile,
    required this.files,
    required this.registry,
    required this.store,
    required super.filePatterns,
  }) : super._();

  final Map<String, SaveFileRule> files;
  final Map<String, RegistrySlot> registry;
  final SaveRegistry? store;

  @override
  int get fileRuleCount => files.length;

  @override
  int get registryValueCount => registry.length;

  /// Pure parser for a trusted Ludusavi manifest for one exact title.
  factory ParsedLudusaviRules.parse(
    String manifest,
    String title,
    String gameDirectory, {
    required String os,
    required Map<String, String> anchors,
    String? windowsProfile,
    Map<String, List<String>> registryValues = const {},
    SaveRegistry? registryStore,
    bool allowWindowsProfile = true,
    bool allowNativeRegistry = false,
  }) {
    final gamePath = p.normalize(p.absolute(gameDirectory));
    final entries = loadYaml(manifest);
    if (entries is! YamlMap || entries[title] is! YamlMap) {
      throw const FormatException('Manifest title missing');
    }
    final game = entries[title] as YamlMap;
    final files = <String, SaveFileRule>{};
    final patterns = <String>[];
    if (game['files'] case final YamlMap rows) {
      if (rows.length > 128) throw const FormatException('Too many file rules');
      for (final row in rows.entries) {
        final key = row.key;
        if (key is! String || key.length > 512 || !_applicable(row.value, os)) {
          continue;
        }
        final parts = key.split('/');
        final anchor = parts.removeAt(0);
        if (parts.isEmpty ||
            parts.length > 20 ||
            !anchor.startsWith('<') ||
            !anchor.endsWith('>')) {
          continue;
        }
        final base = anchors[anchor.substring(1, anchor.length - 1)];
        if (base == null ||
            parts.any(
              (part) =>
                  !isValidSaveSegment(part.replaceAll(_wildcardPattern, 'x')) ||
                  part.contains(_forbiddenGlobChars),
            )) {
          continue;
        }
        final first = parts.indexWhere((s) => s.contains(_wildcardPattern));
        // Never scan an entire AppData or Documents tree.
        if (anchor != '<base>' && first == 0) continue;
        if (anchor != '<base>' &&
            !allowWindowsProfile &&
            windowsProfile == null) {
          throw const FormatException('Profile saves are disabled');
        }
        if (first < 0) {
          final leaf = parts.removeLast();
          files['manifest-${saveRuleKey(key)}'] = SaveFileRule(
            p.joinAll([base, ...parts]),
            exact: leaf,
          );
        } else {
          final pattern = parts.skip(first).join('/');
          if (pattern == '**' && first == 0 ||
              _wildcardPattern.allMatches(pattern).length > 12) {
            continue;
          }
          files['manifest-${saveRuleKey(key)}'] = SaveFileRule(
            p.joinAll([base, ...parts.take(first)]),
            pattern: Glob(pattern, context: p.posix, caseSensitive: true),
            depth: pattern.contains('**') ? 31 : parts.length - first,
          );
        }
        patterns.add(key);
      }
    }
    final values = <String, RegistrySlot>{};
    for (final row in registryValues.entries) {
      final key = row.key;
      final parts = key.split('/');
      final records = game['registry'];
      if (!allowWindowsProfile ||
          windowsProfile != null ||
          (registryStore == null && !allowNativeRegistry)) {
        throw UnsupportedError('Registry saves require native Windows');
      }
      if (records is! YamlMap ||
          !_applicable(records[key], 'windows') ||
          parts.length < 3 ||
          parts.length > 4 ||
          parts[0] != 'HKEY_CURRENT_USER' ||
          parts[1] != 'Software' ||
          parts.last.toLowerCase() != title.toLowerCase() ||
          parts
              .skip(2)
              .any(
                (s) =>
                    !isValidSaveSegment(s) ||
                    !_registryKeySegment.hasMatch(s) ||
                    _blockedRegistrySegments.contains(s.toLowerCase()),
              )) {
        throw const FormatException('Unapproved game registry key');
      }
      for (final name in row.value) {
        if (!_registryValueName.hasMatch(name)) {
          throw const FormatException('Invalid registry value name');
        }
        final label =
            'registry-${saveRuleKey('$key/$name'.toLowerCase())}/value';
        if (values.containsKey(label) || values.length >= 16) {
          throw const FormatException('Invalid registry value list');
        }
        values[label] = (key: parts.skip(1).join(r'\'), name: name);
      }
    }
    if (files.isEmpty && values.isEmpty) {
      throw const FormatException('No compatible save rules');
    }
    return ParsedLudusaviRules(
      game: gamePath,
      windowsProfile: windowsProfile,
      files: files,
      registry: values,
      store: values.isEmpty ? null : registryStore,
      filePatterns: List.unmodifiable(patterns),
    );
  }
}

class SaveFileRule {
  const SaveFileRule(this.path, {this.pattern, this.exact, this.depth = 31});

  final String path;
  final Glob? pattern;
  final String? exact;
  final int depth;

  /// Matches [relative] against this rule.
  ///
  /// For exact rules (no glob wildcards), supply [exactIsDirectory] when known
  /// from the filesystem so dotted directories match descendants and regular
  /// extensionless files reject nested subpaths.
  bool matches(String relative, {bool? exactIsDirectory}) {
    if (exact case final leaf?) {
      if (exactIsDirectory == true) return relative.startsWith('$leaf/');
      if (exactIsDirectory == false) return relative == leaf;
      return relative == leaf || relative.startsWith('$leaf/');
    }
    return pattern?.matches(relative) ?? true;
  }
}

/// The active receipt uses forward-slash paths relative to the executable.
/// Compare case-insensitively on every platform since saves can move across
/// filesystems. A missing asset and its directory must stay reserved too.
class PackagedFiles {
  PackagedFiles(String game, Set<String> paths)
    : _game = p.normalize(p.absolute(game)) {
    for (final entry in paths) {
      final name = entry.toLowerCase();
      _files.add(name);
      for (var i = name.indexOf('/'); i >= 0; i = name.indexOf('/', i + 1)) {
        _directories.add(name.substring(0, i));
      }
    }
  }

  final String _game;
  final _files = <String>{};
  final _directories = <String>{};

  bool conflicts(String target) {
    if (_files.isEmpty || !p.isWithin(_game, target)) return false;
    final name = p
        .split(p.relative(target, from: _game))
        .join('/')
        .toLowerCase();
    if (_files.contains(name) || _directories.contains(name)) return true;
    for (var i = name.indexOf('/'); i >= 0; i = name.indexOf('/', i + 1)) {
      if (_files.contains(name.substring(0, i))) return true;
    }
    return false;
  }
}

bool _applicable(dynamic options, String os) {
  if (options is! YamlMap ||
      options['tags'] is! YamlList ||
      !(options['tags'] as YamlList).contains('save')) {
    return false;
  }
  final conditions = options['when'];
  return conditions == null ||
      (conditions is YamlList &&
          conditions.any(
            (r) =>
                r is YamlMap &&
                r.keys.every((key) => key == 'os') &&
                (r['os'] == null || r['os'] == os),
          ));
}
