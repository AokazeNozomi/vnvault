import 'package:vnvault_client/validation.dart';

import '../../filesystem/build_paths.dart';

const maxArchiveEntries = 20000;

final _posixModePattern = RegExp(r'^[dlcbps-][rwxstST-]{9}$');
final _safePosixFilePattern = RegExp(r'^-[rwx-]{9}$');
final _safePosixDirPattern = RegExp(r'^drwx[rwx-]{6}$');
final _hexModePattern = RegExp(r'^0[xX][0-9a-fA-F]+$');
final _octalModePattern = RegExp(r'^0[0-7]{3,6}$');
final _decimalModePattern = RegExp(r'^[1-9][0-9]*$');
final _windowsAttrPattern = RegExp(r'^[A-Z_.]+$');
final _allowedWindowsAttrChars = RegExp(r'^[DARHSNCIETO_.]+$');
final _innoEntryPattern = RegExp(
  r'^ - "([^"]+)"(?: \(([0-9]+(?:\.[0-9]+)?)\s*(B|KiB|MiB|GiB|TiB|KB|MB|GB|TB)\))?(.*)$',
);

int ratioCap(int archiveBytes, int remainingBytes) {
  if (archiveBytes < 0) {
    throw const FormatException('Invalid archive size');
  }
  const slack = 1024 * 1024;
  if (archiveBytes > (1 << 50)) return remainingBytes;
  final capped = archiveBytes * 500 + slack;
  return capped < remainingBytes ? capped : remainingBytes;
}

/// Validated file metadata from an archive pre-flight listing.
class ArchiveEntry {
  const ArchiveEntry({
    required this.name,
    required this.size,
    this.sizeTolerance = 0,
  });

  final String name;
  final int size;
  final int sizeTolerance;
}

const _maxSevenZipFields = 64;

void _parseSevenZipField(
  String line,
  Map<String, String> target,
  String error,
) {
  if (target.length >= _maxSevenZipFields) {
    throw FormatException(error);
  }
  final eq = line.indexOf(' =');
  if (eq <= 0) {
    throw FormatException(error);
  }
  if (eq + 2 != line.length && line.codeUnitAt(eq + 2) != 0x20) {
    throw FormatException(error);
  }
  final key = line.substring(0, eq);
  if (target.containsKey(key)) {
    throw FormatException(error);
  }
  target[key] = eq + 2 == line.length ? '' : line.substring(eq + 3);
}

Iterable<String> _iterLines(String text) sync* {
  var pos = 0;
  final length = text.length;
  while (pos <= length) {
    final nl = text.indexOf('\n', pos);
    final end = nl < 0 ? length : nl;
    final lineEnd = end > pos && text.codeUnitAt(end - 1) == 0x0D
        ? end - 1
        : end;
    yield text.substring(pos, lineEnd);
    if (nl < 0) break;
    pos = nl + 1;
  }
}

/// Parse and strictly pre-flight `7zz l -slt -p-` output before extraction.
List<ArchiveEntry> parseSevenZipListing(
  String output,
  int remainingBytes, {
  bool windowsSeparators = false,
  int? archiveBytes,
  Set<String> allowedTypes = const {'7z', 'Rar', 'Rar5'},
  int? expectedVolumeCount,
}) {
  if (remainingBytes < 0) {
    throw const FormatException('Patch quota exceeded');
  }
  final maxBytes = archiveBytes == null
      ? remainingBytes
      : ratioCap(archiveBytes, remainingBytes);
  final headerFields = <String, String>{};
  final entries = <ArchiveEntry>[];
  final seen = <String>{};
  final fields = <String, String>{};
  var total = 0;
  var phase = 0; // 0 = preamble, 1 = header, 2 = entries, 3 = split inner preamble
  var sawSplitWrapper = false;

  void flushBlock() {
    if (fields.isEmpty) return;
    final rawPath = fields['Path'];
    if (rawPath == null || rawPath.isEmpty) {
      throw const FormatException('Invalid 7z listing entry');
    }
    if (fields['Encrypted'] == '+') {
      throw const FormatException('Encrypted archive entry');
    }
    if (fields['Anti'] == '+' || fields['Alternate Stream'] == '+') {
      throw const FormatException('Unsafe archive entry');
    }
    if ((fields['Symbolic Link']?.isNotEmpty ?? false) ||
        (fields['Hard Link']?.isNotEmpty ?? false)) {
      throw const FormatException('Unsafe archive link');
    }

    final folder = fields['Folder'];
    final hasTrailingSlash =
        rawPath.endsWith('/') || (windowsSeparators && rawPath.endsWith('\\'));
    final attrIsDir = _checkSevenZipAttributes(
      fields['Attributes'],
      fields['Mode'],
      assumeDir: folder == '+' || hasTrailingSlash,
    );
    if (folder == '-' && (hasTrailingSlash || attrIsDir)) {
      throw const FormatException('Unsafe archive entry');
    }
    final isDir =
        folder == '+' || hasTrailingSlash || (folder == null && attrIsDir);

    var name = hasTrailingSlash
        ? rawPath.substring(0, rawPath.length - 1)
        : rawPath;
    if (windowsSeparators) {
      name = name.replaceAll('\\', '/');
    }
    if (!isPortablePath(name) ||
        name.split('/').any(excludedFromBuild) ||
        !seen.add(name.toLowerCase()) ||
        seen.length > maxArchiveEntries) {
      throw const FormatException('Unsafe archive entry');
    }
    if (!isDir) {
      final sizeText = fields['Size'];
      final size = sizeText == null ? null : int.tryParse(sizeText);
      if (size == null || size < 0) {
        throw const FormatException('Invalid archive entry size');
      }
      if (size > maxBytes - total) {
        throw const FormatException('Patch quota exceeded');
      }
      total += size;
      entries.add(ArchiveEntry(name: name, size: size));
    }
    fields.clear();
  }

  for (final line in _iterLines(output)) {
    if (phase == 0) {
      final trimmed = line.trimRight();
      if (trimmed == '--') {
        phase = 1;
      } else if (trimmed == '----------' ||
          trimmed.startsWith('WARNING:') ||
          trimmed.startsWith('ERROR:')) {
        throw const FormatException('Invalid 7z listing');
      }
      continue;
    }
    if (phase == 1) {
      final trimmed = line.trimRight();
      if (trimmed == '----' &&
          expectedVolumeCount != null &&
          !sawSplitWrapper &&
          headerFields['Type'] == 'Split') {
        if ((headerFields['Warnings']?.isNotEmpty ?? false) ||
            (headerFields['Errors']?.isNotEmpty ?? false)) {
          throw const FormatException('Invalid 7z header');
        }
        final volumes = int.tryParse(headerFields['Volumes'] ?? '');
        if (volumes == null || volumes != expectedVolumeCount) {
          throw const FormatException('Unexpected split volume count');
        }
        final totalPhysical = int.tryParse(
          headerFields['Total Physical Size'] ?? '',
        );
        if (archiveBytes != null &&
            (totalPhysical == null || totalPhysical != archiveBytes)) {
          throw const FormatException('Unexpected split archive size');
        }
        sawSplitWrapper = true;
        headerFields.clear();
        phase = 3;
        continue;
      }
      if (trimmed == '----------') {
        if (headerFields.isEmpty) {
          throw const FormatException('Invalid 7z listing');
        }
        final type = headerFields['Type'];
        if (type == null || !allowedTypes.contains(type)) {
          throw const FormatException('Unexpected archive format');
        }
        if ((headerFields['Warnings']?.isNotEmpty ?? false) ||
            (headerFields['Errors']?.isNotEmpty ?? false)) {
          throw const FormatException('Invalid 7z header');
        }
        for (final key in const ['Tail Size', 'Offset']) {
          final raw = headerFields[key];
          if (raw != null && raw.isNotEmpty) {
            final parsed = int.tryParse(raw);
            if (parsed == null || parsed != 0) {
              throw const FormatException('Unexpected archive offset or tail');
            }
          }
        }
        phase = 2;
        continue;
      }
      if (trimmed.startsWith('WARNING:') || trimmed.startsWith('ERROR:')) {
        throw const FormatException('Invalid 7z listing');
      }
      if (line.trim().isEmpty) continue;
      _parseSevenZipField(line, headerFields, 'Invalid 7z header');
      continue;
    }
    if (phase == 3) {
      final trimmed = line.trimRight();
      if (trimmed == '--') {
        phase = 1;
      } else if (trimmed == '----------' ||
          trimmed.startsWith('WARNING:') ||
          trimmed.startsWith('ERROR:')) {
        throw const FormatException('Invalid 7z listing');
      }
      continue;
    }
    if (line.trim().isEmpty) {
      flushBlock();
      continue;
    }
    _parseSevenZipField(line, fields, 'Invalid 7z listing entry');
  }
  if (phase != 2) {
    throw const FormatException('Invalid 7z listing');
  }
  flushBlock();
  return entries;
}

bool _checkPosixModeString(String token) {
  if (_safePosixFilePattern.hasMatch(token)) return false;
  if (_safePosixDirPattern.hasMatch(token)) return true;
  throw const FormatException('Unsafe archive entry mode');
}

bool _checkSevenZipAttributes(
  String? attributes,
  String? mode, {
  required bool assumeDir,
}) {
  var isDir = assumeDir;
  final numericTokens = <String>[];
  if (attributes != null && attributes.isNotEmpty) {
    for (final token in attributes.trim().split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      if (_posixModePattern.hasMatch(token)) {
        if (_checkPosixModeString(token)) isDir = true;
      } else if (_hexModePattern.hasMatch(token) ||
          _octalModePattern.hasMatch(token) ||
          _decimalModePattern.hasMatch(token)) {
        numericTokens.add(token);
      } else if (_windowsAttrPattern.hasMatch(token)) {
        if (token.contains('L')) {
          throw const FormatException('Unsafe archive link attribute');
        }
        if (!_allowedWindowsAttrChars.hasMatch(token)) {
          throw const FormatException('Unsafe archive entry mode');
        }
        if (token.contains('D')) isDir = true;
      } else {
        throw const FormatException('Unsafe archive entry mode');
      }
    }
  }
  if (mode != null && mode.isNotEmpty) {
    final token = mode.trim();
    if (_posixModePattern.hasMatch(token)) {
      if (_checkPosixModeString(token)) isDir = true;
    } else if (_hexModePattern.hasMatch(token) ||
        _octalModePattern.hasMatch(token) ||
        _decimalModePattern.hasMatch(token)) {
      numericTokens.add(token);
    } else {
      throw const FormatException('Unsafe archive entry mode');
    }
  }
  final parsedModes = [
    for (final token in numericTokens) _parseNumericMode(token),
  ];
  for (final parsed in parsedModes) {
    if ((parsed & 0xF000) == 0x4000) isDir = true;
  }
  for (final parsed in parsedModes) {
    _validateNumericMode(parsed, assumeDir: isDir);
  }
  return isDir;
}

int _parseNumericMode(String token) {
  final parsed = _hexModePattern.hasMatch(token)
      ? int.tryParse(token.substring(2), radix: 16)
      : _octalModePattern.hasMatch(token)
      ? int.tryParse(token, radix: 8)
      : int.tryParse(token);
  if (parsed == null || parsed < 0 || parsed > 0xFFFF) {
    throw const FormatException('Unsafe archive entry mode');
  }
  return parsed;
}

void _validateNumericMode(int parsed, {required bool assumeDir}) {
  final fileType = parsed & 0xF000;
  if (fileType != 0 && fileType != 0x8000 && fileType != 0x4000) {
    throw const FormatException('Unsafe archive entry mode');
  }
  if ((parsed & 0x0E00) != 0) {
    throw const FormatException('Unsafe archive entry mode');
  }
  if ((assumeDir || fileType == 0x4000) && (parsed & 0x01C0) != 0x01C0) {
    throw const FormatException('Unsafe archive directory mode');
  }
}

/// Parse and strictly pre-flight `innoextract --list --silent` output.
List<ArchiveEntry> parseInnoListing(
  String output,
  int remainingBytes, {
  int? archiveBytes,
}) {
  if (remainingBytes < 0) {
    throw const FormatException('Patch quota exceeded');
  }
  final maxBytes = archiveBytes == null
      ? remainingBytes
      : ratioCap(archiveBytes, remainingBytes);
  final entries = <ArchiveEntry>[];
  final seen = <String>{};
  var total = 0;

  for (final rawLine in _iterLines(output)) {
    if (rawLine.trim().isEmpty) continue;
    final lowerLine = rawLine.toLowerCase();
    if (lowerLine.contains('encrypted') || rawLine.contains(' -> ')) {
      throw const FormatException('Unsafe Inno entry');
    }
    final match = _innoEntryPattern.firstMatch(rawLine);
    if (match == null) {
      throw const FormatException('Unsafe Inno entry');
    }
    final rawName = match.group(1)!;
    final amountText = match.group(2);
    final unit = match.group(3);
    final trailing = (match.group(4) ?? '').toLowerCase();
    if (trailing.contains('symlink') || trailing.contains('link')) {
      throw const FormatException('Unsafe Inno entry');
    }

    final isDir = rawName.endsWith('/');
    final name = isDir ? rawName.substring(0, rawName.length - 1) : rawName;
    if (!isPortablePath(name) ||
        name.split('/').any(excludedFromBuild) ||
        !seen.add(name.toLowerCase()) ||
        seen.length > maxArchiveEntries) {
      throw const FormatException('Unsafe Inno entry');
    }
    if (isDir) continue;
    if (amountText == null || unit == null) {
      throw const FormatException('Unsafe Inno entry');
    }

    final amount = double.tryParse(amountText);
    if (amount == null || amount.isNaN || amount.isInfinite || amount < 0) {
      throw const FormatException('Invalid Inno entry size');
    }
    final multiplier = switch (unit) {
      'B' => 1,
      'KiB' => 1024,
      'MiB' => 1024 * 1024,
      'GiB' => 1024 * 1024 * 1024,
      'TiB' => 1024 * 1024 * 1024 * 1024,
      'KB' => 1000,
      'MB' => 1000 * 1000,
      'GB' => 1000 * 1000 * 1000,
      'TB' => 1000 * 1000 * 1000 * 1000,
      _ => throw const FormatException('Invalid Inno entry size'),
    };
    final exact = unit == 'B';
    final int? size;
    if (exact) {
      size = int.tryParse(amountText);
    } else {
      final scaled = amount * multiplier;
      if (!scaled.isFinite || scaled < 0 || scaled > maxBytes - total) {
        throw const FormatException('Patch quota exceeded');
      }
      size = scaled.ceil();
    }
    if (size == null || size < 0) {
      throw const FormatException('Invalid Inno entry size');
    }
    if (size > maxBytes - total) {
      throw const FormatException('Patch quota exceeded');
    }
    total += size;
    entries.add(
      ArchiveEntry(
        name: name,
        size: size,
        sizeTolerance: exact ? 0 : multiplier,
      ),
    );
  }
  return entries;
}

/// Strip a single unambiguous top-level wrapper directory from extracted paths.
/// Used only during inbox promotion so flat build overlays keep their layout.
Map<String, T> stripSingleWrapperDirectory<T>(Map<String, T> files) {
  if (files.isEmpty) return files;
  String? wrapper;
  for (final key in files.keys) {
    final slash = key.indexOf('/');
    if (slash <= 0 || slash == key.length - 1) return files;
    final top = key.substring(0, slash);
    if (wrapper == null) {
      wrapper = top;
    } else if (wrapper != top) {
      return files;
    }
  }
  if (wrapper == null) return files;
  final prefix = '$wrapper/';
  final stripped = <String, T>{};
  final seen = <String>{};
  for (final entry in files.entries) {
    final next = entry.key.substring(prefix.length);
    if (!isPortablePath(next) || !seen.add(next.toLowerCase())) {
      return files;
    }
    stripped[next] = entry.value;
  }
  return stripped;
}
