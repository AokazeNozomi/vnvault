import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as path;

import 'paths.dart';

const maxArchiveEntries = 20000;
const _maxListingBytes = 64 * 1024 * 1024;
const _extractTimeout = Duration(minutes: 2);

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

int _ratioCap(int archiveBytes, int remainingBytes) {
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
    required this.isDirectory,
    this.exactSize = true,
    this.sizeTolerance = 0,
  });

  final String name;
  final int size;
  final bool isDirectory;
  final bool exactSize;
  final int sizeTolerance;
}

/// Resolve an external archive tool from an explicit override, standard POSIX
/// paths, or PATH entries without passing the parent environment to children.
String? resolveArchiveTool(List<String> candidates, {String? override}) {
  if (override != null && override.isNotEmpty) {
    return File(override).existsSync() ? override : null;
  }
  final pathEnv = Platform.environment['PATH'] ?? '';
  final separator = Platform.isWindows ? ';' : ':';
  final dirs = <String>[
    if (!Platform.isWindows) ...['/usr/bin', '/usr/local/bin', '/bin'],
    ...pathEnv.split(separator).where((entry) => entry.isNotEmpty),
  ];
  for (final name in candidates) {
    final exe = Platform.isWindows && !name.toLowerCase().endsWith('.exe')
        ? '$name.exe'
        : name;
    for (final dir in dirs) {
      final candidate = File(path.join(dir, exe));
      if (candidate.existsSync()) return candidate.path;
    }
  }
  return null;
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
}) {
  if (remainingBytes < 0) {
    throw const FormatException('Patch quota exceeded');
  }
  final maxBytes = archiveBytes == null
      ? remainingBytes
      : _ratioCap(archiveBytes, remainingBytes);
  final headerFields = <String, String>{};
  final entries = <ArchiveEntry>[];
  final seen = <String>{};
  final fields = <String, String>{};
  var total = 0;
  var phase = 0; // 0 = preamble, 1 = header, 2 = entries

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
    if (!portablePath(name) ||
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
      entries.add(
        ArchiveEntry(
          name: name,
          size: size,
          isDirectory: false,
          exactSize: true,
        ),
      );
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
      : _ratioCap(archiveBytes, remainingBytes);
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
    if (!portablePath(name) ||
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
        isDirectory: false,
        exactSize: exact,
        sizeTolerance: exact ? 0 : multiplier,
      ),
    );
  }
  return entries;
}

/// Strip a single unambiguous top-level wrapper directory from extracted paths.
/// Used only during inbox promotion so flat build overlays keep their layout.
Map<String, File> stripSingleWrapperDirectory(Map<String, File> files) {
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
  final stripped = <String, File>{};
  final seen = <String>{};
  for (final entry in files.entries) {
    final next = entry.key.substring(prefix.length);
    if (!portablePath(next) || !seen.add(next.toLowerCase())) {
      return files;
    }
    stripped[next] = entry.value;
  }
  return stripped;
}

enum _ArchiveFormat { zip, sevenZip, rar4, rar5, exe }

Future<_ArchiveFormat> _detectFormat(String archive) async {
  final header = await _readHeader(archive, 8);
  if (_startsWith(header, const [0x50, 0x4B, 0x03, 0x04]) ||
      _startsWith(header, const [0x50, 0x4B, 0x05, 0x06])) {
    return _ArchiveFormat.zip;
  }
  if (_startsWith(header, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    return _ArchiveFormat.sevenZip;
  }
  if (_startsWith(header, const [
    0x52,
    0x61,
    0x72,
    0x21,
    0x1A,
    0x07,
    0x01,
    0x00,
  ])) {
    return _ArchiveFormat.rar5;
  }
  if (_startsWith(header, const [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])) {
    return _ArchiveFormat.rar4;
  }
  if (_startsWith(header, const [0x4D, 0x5A])) {
    return _ArchiveFormat.exe;
  }
  throw const FormatException('Unsupported archive format');
}

bool _startsWith(Uint8List bytes, List<int> magic) {
  if (bytes.length < magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return false;
  }
  return true;
}

Future<Uint8List> _readHeader(String archive, int count) async {
  final handle = await File(archive).open();
  try {
    return await handle.read(count);
  } finally {
    await handle.close();
  }
}

Future<bool> _hasZipEocd(String archive) async {
  const maxTail = 65557;
  final file = File(archive);
  final length = await file.length();
  if (length < 22) return false;
  final start = length > maxTail ? length - maxTail : 0;
  final handle = await file.open();
  try {
    await handle.setPosition(start);
    final tail = await handle.read(length - start);
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] == 0x50 &&
          tail[i + 1] == 0x4B &&
          tail[i + 2] == 0x05 &&
          tail[i + 3] == 0x06) {
        return true;
      }
    }
    return false;
  } finally {
    await handle.close();
  }
}

/// Extract an archive into generated ordinal files inside [workspaceDir].
/// Archive-supplied names are manifest keys only, never output destinations.
Future<(Map<String, File>, int)> extractArchive({
  required String archive,
  required String workspaceDir,
  required String zipPrefix,
  required int remainingBytes,
  required String Function() nextOrdinalName,
  String? sevenZipPath,
  String? innoExtractPath,
}) async {
  final format = await _detectFormat(archive);
  final archiveBytes = await File(archive).length();
  final maxBytes = _ratioCap(archiveBytes, remainingBytes);
  if (format == _ArchiveFormat.zip) {
    final result = await Isolate.run(
      () => _unpackZip(archive, zipPrefix, remainingBytes, archiveBytes),
    );
    return (
      result.$1.map((name, source) => MapEntry(name, File(source))),
      result.$2,
    );
  }

  if (format == _ArchiveFormat.exe) {
    final innoTool = resolveArchiveTool(const [
      'innoextract',
    ], override: innoExtractPath);
    if (innoTool != null) {
      final listing = await _runBounded(innoTool, [
        '--list',
        '--silent',
        '--',
        archive,
      ]);
      if (listing.exitCode == 0) {
        final entries = parseInnoListing(
          listing.stdout,
          remainingBytes,
          archiveBytes: archiveBytes,
        );
        return _extractWithExternal(
          tool: innoTool,
          workspaceDir: workspaceDir,
          maxBytes: maxBytes,
          entries: entries,
          nextOrdinalName: nextOrdinalName,
          buildArgs: (tempDir) => [
            '--extract',
            '--silent',
            '--output-dir',
            tempDir,
            '--',
            archive,
          ],
        );
      }
    }
    if (await _hasZipEocd(archive)) {
      final result = await Isolate.run(
        () => _unpackZip(archive, zipPrefix, remainingBytes, archiveBytes),
      );
      return (
        result.$1.map((name, source) => MapEntry(name, File(source))),
        result.$2,
      );
    }
    throw const FormatException('Unsupported archive format');
  }

  final (typeFlag, allowedTypes) = switch (format) {
    _ArchiveFormat.sevenZip => ('-t7z', const {'7z'}),
    _ArchiveFormat.rar4 => ('-trar', const {'Rar'}),
    _ArchiveFormat.rar5 => ('-trar5', const {'Rar5'}),
    _ => throw const FormatException('Unsupported archive format'),
  };
  final sevenZip = resolveArchiveTool(const [
    '7zz',
    '7z',
  ], override: sevenZipPath);
  if (sevenZip == null) {
    throw const FormatException('Archive extractor unavailable');
  }
  final listing = await _runBounded(sevenZip, [
    'l',
    '-slt',
    typeFlag,
    '-sccUTF-8',
    '-p-',
    '--',
    archive,
  ]);
  if (listing.exitCode != 0) {
    throw const FormatException('Unsupported or encrypted archive');
  }
  final entries = parseSevenZipListing(
    listing.stdout,
    remainingBytes,
    windowsSeparators: Platform.isWindows,
    archiveBytes: archiveBytes,
    allowedTypes: allowedTypes,
  );
  return _extractWithExternal(
    tool: sevenZip,
    workspaceDir: workspaceDir,
    maxBytes: maxBytes,
    entries: entries,
    nextOrdinalName: nextOrdinalName,
    buildArgs: (tempDir) => [
      'x',
      '-y',
      typeFlag,
      '-sccUTF-8',
      '-p-',
      '-o$tempDir',
      '--',
      archive,
    ],
  );
}

Future<void> _restoreOwnerPermissions(String dir) async {
  if (Platform.isWindows) return;
  final chmod = File('/usr/bin/chmod').existsSync()
      ? '/usr/bin/chmod'
      : File('/bin/chmod').existsSync()
      ? '/bin/chmod'
      : null;
  if (chmod == null) return;
  try {
    if (!await Directory(dir).exists()) return;
    await Process.run(
      chmod,
      ['-R', 'u+rwx', '--', dir],
      environment: const {'LC_ALL': 'C'},
      includeParentEnvironment: false,
    );
  } on ProcessException {
    // Best-effort permission restoration for cleanup.
  } on FileSystemException {
    // Best-effort permission restoration for cleanup.
  }
}

bool _isTransientFsError(FileSystemException error) {
  if (error is PathNotFoundException) return true;
  final code = error.osError?.errorCode;
  return code == 2 || (Platform.isWindows && code == 32);
}

Future<({int bytes, int count, bool unreadable})> _measureTempDir(
  String tempDir,
) async {
  var total = 0;
  var count = 0;
  final pending = <Directory>[Directory(tempDir)];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    try {
      await for (final entity in current.list(followLinks: false)) {
        count++;
        try {
          final type = await FileSystemEntity.type(
            entity.path,
            followLinks: false,
          );
          if (type == FileSystemEntityType.directory) {
            pending.add(Directory(entity.path));
          } else if (type == FileSystemEntityType.file) {
            final stat = await FileStat.stat(entity.path);
            if (stat.size > 0) total += stat.size;
          }
        } on FileSystemException catch (error) {
          if (!_isTransientFsError(error)) {
            return (bytes: total, count: count, unreadable: true);
          }
        }
      }
    } on FileSystemException catch (error) {
      if (!_isTransientFsError(error)) {
        return (bytes: total, count: count, unreadable: true);
      }
    }
  }
  return (bytes: total, count: count, unreadable: false);
}

int _liveExtractByteCap(List<ArchiveEntry> entries, int maxBytes) {
  var total = 0;
  for (final entry in entries) {
    if (entry.size > maxBytes - total) return maxBytes;
    total += entry.size;
    if (entry.sizeTolerance > maxBytes - total) return maxBytes;
    total += entry.sizeTolerance;
  }
  return total;
}

Future<(Map<String, File>, int)> _extractWithExternal({
  required String tool,
  required String workspaceDir,
  required int maxBytes,
  required List<ArchiveEntry> entries,
  required String Function() nextOrdinalName,
  required List<String> Function(String tempDir) buildArgs,
}) async {
  final expectedByName = <String, ArchiveEntry>{
    for (final entry in entries) entry.name: entry,
  };
  final liveMaxBytes = _liveExtractByteCap(entries, maxBytes);
  final rawTemp = await Directory(workspaceDir).createTemp('.extract-');
  final tempDir = await rawTemp.resolveSymbolicLinks();
  Timer? monitor;
  var quotaExceeded = false;
  var monitorUnreadable = false;
  var polling = false;
  try {
    final result = await _runBounded(
      tool,
      buildArgs(tempDir),
      onStarted: (process) {
        monitor = Timer.periodic(const Duration(milliseconds: 250), (_) async {
          if (polling || quotaExceeded || monitorUnreadable) return;
          polling = true;
          try {
            final usage = await _measureTempDir(tempDir);
            if (usage.unreadable) {
              monitorUnreadable = true;
              process.kill(ProcessSignal.sigkill);
            } else if (usage.bytes > liveMaxBytes ||
                usage.count > maxArchiveEntries) {
              quotaExceeded = true;
              process.kill(ProcessSignal.sigkill);
            }
          } finally {
            polling = false;
          }
        });
      },
    );
    monitor?.cancel();
    monitor = null;
    if (monitorUnreadable) {
      throw const FormatException('Unreadable archive directory');
    }
    if (quotaExceeded) {
      throw const FormatException('Patch quota exceeded');
    }
    if (result.exitCode != 0) {
      throw const FormatException('Archive extraction failed');
    }
    await _restoreOwnerPermissions(tempDir);

    final found = <String, File>{};
    final pendingDirs = <Directory>[Directory(tempDir)];
    var actualTotal = 0;
    while (pendingDirs.isNotEmpty) {
      final current = pendingDirs.removeLast();
      await for (final entity in current.list(followLinks: false)) {
        final type = await FileSystemEntity.type(
          entity.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.link) {
          throw const FormatException('Archive extracted a symlink');
        }
        if (type == FileSystemEntityType.directory) {
          pendingDirs.add(Directory(entity.path));
          continue;
        }
        if (type != FileSystemEntityType.file) {
          throw const FormatException('Archive extracted an unsupported entry');
        }
        final rel = path
            .split(path.relative(entity.path, from: tempDir))
            .join('/');
        if (!portablePath(rel) || found.containsKey(rel)) {
          throw const FormatException('Archive extracted an unsafe path');
        }
        final expected = expectedByName[rel];
        if (expected == null) {
          throw const FormatException('Archive extracted an unexpected file');
        }
        final stat = await FileStat.stat(entity.path);
        if (stat.type != FileSystemEntityType.file || stat.size < 0) {
          throw const FormatException('Archive extracted an invalid file');
        }
        if ((stat.size - expected.size).abs() > expected.sizeTolerance) {
          throw const FormatException('Archive file size mismatch');
        }
        if (stat.size > maxBytes - actualTotal) {
          throw const FormatException('Patch quota exceeded');
        }
        actualTotal += stat.size;
        found[rel] = File(entity.path);
      }
    }
    if (found.length != expectedByName.length) {
      throw const FormatException('Archive extraction incomplete');
    }

    final outputs = <String, File>{};
    final names = found.keys.toList()..sort();
    for (final name in names) {
      final destination = path.join(workspaceDir, nextOrdinalName());
      outputs[name] = await found[name]!.rename(destination);
    }
    return (outputs, actualTotal);
  } finally {
    monitor?.cancel();
    await _restoreOwnerPermissions(tempDir);
    try {
      await Directory(tempDir).delete(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup; parent workspace disposal removes leftovers.
    }
  }
}

Future<({int exitCode, String stdout})> _runBounded(
  String executable,
  List<String> args, {
  void Function(Process process)? onStarted,
}) async {
  final process = await Process.start(
    executable,
    args,
    environment: const {'LC_ALL': 'C'},
    includeParentEnvironment: false,
  );
  onStarted?.call(process);
  unawaited(process.stdin.close());
  unawaited(process.stderr.drain<void>());
  var timedOut = false;
  var overflow = false;
  final timer = Timer(_extractTimeout, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });
  final buffer = BytesBuilder(copy: false);
  try {
    await for (final chunk in process.stdout) {
      if (buffer.length + chunk.length > _maxListingBytes) {
        overflow = true;
        process.kill(ProcessSignal.sigkill);
        break;
      }
      buffer.add(chunk);
    }
    final exitCode = await process.exitCode;
    if (timedOut) {
      throw const FormatException('Archive extraction timed out');
    }
    if (overflow) {
      throw const FormatException('Archive listing too large');
    }
    return (exitCode: exitCode, stdout: utf8.decode(buffer.takeBytes()));
  } catch (_) {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode;
    rethrow;
  } finally {
    timer.cancel();
  }
}

(Map<String, String>, int) _unpackZip(
  String archive,
  String prefix,
  int remaining,
  int archiveBytes,
) {
  final maxBytes = _ratioCap(archiveBytes, remaining);
  final input = InputFileStream(archive);
  final reader = File(archive).openSync();
  try {
    final files = <String, ZipFile>{};
    final seen = <String>{};
    final ranges = <({int start, int end})>[];
    var total = 0;
    for (final entry in ZipDirectory().headers(input, verify: true)) {
      final dir = entry.filename.endsWith('/');
      final name = dir
          ? entry.filename.substring(0, entry.filename.length - 1)
          : entry.filename;
      final mode = (entry.externalFileAttributes >> 16) & 0xf000;
      if (!portablePath(name) ||
          name.split('/').any(excludedFromBuild) ||
          mode != 0 && mode != (dir ? 0x4000 : 0x8000) ||
          (entry.generalPurposeBitFlag & 1) != 0 ||
          (entry.compressionMethod != 0 && entry.compressionMethod != 8) ||
          !seen.add(name.toLowerCase()) ||
          seen.length > maxArchiveEntries) {
        throw const FormatException('Unsafe ZIP entry');
      }
      final offset = entry.localHeaderOffset;
      if (offset < 0 || offset > archiveBytes - 30) {
        throw const FormatException('Unsafe ZIP entry offset');
      }
      reader.setPositionSync(offset);
      final localHeader = reader.readSync(30);
      if (localHeader.length != 30 ||
          localHeader[0] != 0x50 ||
          localHeader[1] != 0x4B ||
          localHeader[2] != 0x03 ||
          localHeader[3] != 0x04) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localFlags = localHeader[6] | (localHeader[7] << 8);
      final localMethod = localHeader[8] | (localHeader[9] << 8);
      if ((localFlags & 1) != 0) {
        throw const FormatException('Unsafe ZIP entry');
      }
      if (localMethod != entry.compressionMethod) {
        throw const FormatException('ZIP headers disagree');
      }
      final fnLen = localHeader[26] | (localHeader[27] << 8);
      final exLen = localHeader[28] | (localHeader[29] << 8);
      final headerBytes = 30 + fnLen + exLen;
      if (headerBytes > archiveBytes - offset) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localNameBytes = reader.readSync(fnLen);
      if (localNameBytes.length != fnLen) {
        throw const FormatException('Invalid ZIP local header');
      }
      final localRawName = utf8.decode(localNameBytes, allowMalformed: false);
      final localNormalized = localRawName.endsWith('/')
          ? localRawName.substring(0, localRawName.length - 1)
          : localRawName;
      if (localNormalized != name) {
        throw const FormatException('ZIP headers disagree');
      }
      final compressed = entry.compressedSize;
      if (compressed < 0 || compressed > archiveBytes - offset - headerBytes) {
        throw const FormatException('Patch quota exceeded');
      }
      ranges.add((start: offset, end: offset + headerBytes + compressed));
      if (dir) continue;
      final length = entry.uncompressedSize;
      if (length < 0 ||
          length > maxBytes - total ||
          length > compressed * 500 + 1024 * 1024) {
        throw const FormatException('Patch quota exceeded');
      }
      total += length;
      final file = entry.file!;
      if (file.filename != name || file.uncompressedSize != length) {
        throw const FormatException('ZIP headers disagree');
      }
      files[name] = file;
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    for (var i = 1; i < ranges.length; i++) {
      if (ranges[i].start < ranges[i - 1].end) {
        throw const FormatException('Overlapping ZIP entries');
      }
    }
    final outputs = <String, String>{};
    for (final entry in files.entries) {
      final output = '$prefix-${outputs.length}';
      final sink = OutputFileStream(output);
      try {
        entry.value
          ..verify = true
          ..throwOnError = true
          ..decompress(sink);
      } finally {
        sink.closeSync();
      }
      outputs[entry.key] = output;
    }
    return (outputs, total);
  } finally {
    reader.closeSync();
    input.closeSync();
  }
}
