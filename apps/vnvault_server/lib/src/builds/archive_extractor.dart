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
final _hexModePattern = RegExp(r'^0[xX][0-9a-fA-F]+$');
final _octalModePattern = RegExp(r'^[0-7]{4,7}$');
final _decimalModePattern = RegExp(r'^[0-9]+$');
final _windowsAttrPattern = RegExp(r'^[A-Z_]+$');
final _innoEntryPattern = RegExp(
  r'^ - "([^"]+)"(?: \(([0-9]+(?:\.[0-9]+)?)\s*(B|KiB|MiB|GiB|TiB|KB|MB|GB|TB)\))?(.*)$',
);

/// Validated file metadata from an archive pre-flight listing.
class ArchiveEntry {
  const ArchiveEntry({
    required this.name,
    required this.size,
    required this.isDirectory,
    this.exactSize = true,
  });

  final String name;
  final int size;
  final bool isDirectory;
  final bool exactSize;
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

/// Parse and strictly pre-flight `7zz l -slt -p-` output before extraction.
List<ArchiveEntry> parseSevenZipListing(
  String output,
  int remainingBytes, {
  bool windowsSeparators = false,
}) {
  if (remainingBytes < 0) {
    throw const FormatException('Patch quota exceeded');
  }
  final lines = output.split(RegExp(r'\r?\n'));
  var start = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trimRight() == '----------') {
      start = i + 1;
      break;
    }
  }
  if (start < 0) {
    throw const FormatException('Invalid 7z listing');
  }

  final blocks = <List<String>>[];
  var current = <String>[];
  for (var i = start; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) {
      if (current.isNotEmpty) {
        blocks.add(current);
        current = <String>[];
      }
      continue;
    }
    current.add(line);
  }
  if (current.isNotEmpty) blocks.add(current);

  final entries = <ArchiveEntry>[];
  final seen = <String>{};
  var total = 0;

  for (final block in blocks) {
    final fields = <String, String>{};
    for (final line in block) {
      final eq = line.indexOf(' =');
      if (eq <= 0) {
        throw const FormatException('Invalid 7z listing entry');
      }
      final key = line.substring(0, eq);
      final value = eq + 3 <= line.length && line.codeUnitAt(eq + 2) == 0x20
          ? line.substring(eq + 3)
          : '';
      fields[key] = value;
    }
    final rawPath = fields['Path'];
    if (rawPath == null || rawPath.isEmpty) {
      throw const FormatException('Invalid 7z listing entry');
    }
    if (fields['Encrypted'] == '+') {
      throw const FormatException('Encrypted archive entry');
    }
    if ((fields['Symbolic Link']?.isNotEmpty ?? false) ||
        (fields['Hard Link']?.isNotEmpty ?? false)) {
      throw const FormatException('Unsafe archive link');
    }

    final attrIsDir = _checkSevenZipAttributes(
      fields['Attributes'],
      fields['Mode'],
    );
    final folder = fields['Folder'];
    final hasTrailingSlash =
        rawPath.endsWith('/') || (windowsSeparators && rawPath.endsWith('\\'));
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
    if (isDir) continue;

    final sizeText = fields['Size'];
    final size = sizeText == null ? null : int.tryParse(sizeText);
    if (size == null || size < 0) {
      throw const FormatException('Invalid archive entry size');
    }
    if (size > remainingBytes - total) {
      throw const FormatException('Patch quota exceeded');
    }
    total += size;
    entries.add(
      ArchiveEntry(name: name, size: size, isDirectory: false, exactSize: true),
    );
  }
  return entries;
}

bool _checkSevenZipAttributes(String? attributes, String? mode) {
  var isDir = false;
  if (attributes != null && attributes.isNotEmpty) {
    for (final token in attributes.trim().split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      if (_posixModePattern.hasMatch(token)) {
        final type = token[0];
        if (type != '-' && type != 'd') {
          throw const FormatException('Unsafe archive entry mode');
        }
        if (type == 'd') isDir = true;
      } else if (_hexModePattern.hasMatch(token) ||
          _octalModePattern.hasMatch(token) ||
          _decimalModePattern.hasMatch(token)) {
        if (_checkNumericMode(token)) isDir = true;
      } else if (_windowsAttrPattern.hasMatch(token)) {
        if (token.contains('L')) {
          throw const FormatException('Unsafe archive link attribute');
        }
        if (token.contains('D')) isDir = true;
      }
    }
  }
  if (mode != null && mode.isNotEmpty) {
    final token = mode.trim();
    if (_posixModePattern.hasMatch(token)) {
      final type = token[0];
      if (type != '-' && type != 'd') {
        throw const FormatException('Unsafe archive entry mode');
      }
      if (type == 'd') isDir = true;
    } else if (_hexModePattern.hasMatch(token) ||
        _octalModePattern.hasMatch(token) ||
        _decimalModePattern.hasMatch(token)) {
      if (_checkNumericMode(token)) isDir = true;
    } else {
      throw const FormatException('Unsafe archive entry mode');
    }
  }
  return isDir;
}

bool _checkNumericMode(String token) {
  final parsed = _hexModePattern.hasMatch(token)
      ? int.tryParse(token.substring(2), radix: 16)
      : _octalModePattern.hasMatch(token)
      ? int.tryParse(token, radix: 8)
      : int.tryParse(token);
  if (parsed == null || parsed < 0) {
    throw const FormatException('Unsafe archive entry mode');
  }
  final fileType = parsed & 0xF000;
  if (fileType != 0 && fileType != 0x8000 && fileType != 0x4000) {
    throw const FormatException('Unsafe archive entry mode');
  }
  return fileType == 0x4000;
}

/// Parse and strictly pre-flight `innoextract --list --silent` output.
List<ArchiveEntry> parseInnoListing(String output, int remainingBytes) {
  if (remainingBytes < 0) {
    throw const FormatException('Patch quota exceeded');
  }
  final entries = <ArchiveEntry>[];
  final seen = <String>{};
  var total = 0;

  for (final rawLine in output.split(RegExp(r'\r?\n'))) {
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
    final size = exact
        ? int.tryParse(amountText)
        : (amount * multiplier).ceil();
    if (size == null || size < 0) {
      throw const FormatException('Invalid Inno entry size');
    }
    if (size > remainingBytes - total) {
      throw const FormatException('Patch quota exceeded');
    }
    total += size;
    entries.add(
      ArchiveEntry(
        name: name,
        size: size,
        isDirectory: false,
        exactSize: exact,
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

enum _ArchiveFormat { zip, sevenZip, exe }

Future<_ArchiveFormat> _detectFormat(String archive) async {
  final header = await _readHeader(archive, 8);
  if (_startsWith(header, const [0x50, 0x4B, 0x03, 0x04]) ||
      _startsWith(header, const [0x50, 0x4B, 0x05, 0x06])) {
    return _ArchiveFormat.zip;
  }
  if (_startsWith(header, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    return _ArchiveFormat.sevenZip;
  }
  if (_startsWith(header, const [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07])) {
    return _ArchiveFormat.sevenZip;
  }
  final ext = path.extension(archive).toLowerCase();
  if (ext == '.zip') return _ArchiveFormat.zip;
  if (ext == '.7z' || ext == '.rar') return _ArchiveFormat.sevenZip;
  if (_startsWith(header, const [0x4D, 0x5A]) || ext == '.exe') {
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
  if (format == _ArchiveFormat.zip) {
    final result = await Isolate.run(
      () => _unpackZip(archive, zipPrefix, remainingBytes),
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
        final entries = parseInnoListing(listing.stdout, remainingBytes);
        return _extractWithExternal(
          tool: innoTool,
          workspaceDir: workspaceDir,
          remainingBytes: remainingBytes,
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
        () => _unpackZip(archive, zipPrefix, remainingBytes),
      );
      return (
        result.$1.map((name, source) => MapEntry(name, File(source))),
        result.$2,
      );
    }
  }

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
  );
  return _extractWithExternal(
    tool: sevenZip,
    workspaceDir: workspaceDir,
    remainingBytes: remainingBytes,
    entries: entries,
    nextOrdinalName: nextOrdinalName,
    buildArgs: (tempDir) => [
      'x',
      '-y',
      '-sccUTF-8',
      '-p-',
      '-o$tempDir',
      '--',
      archive,
    ],
  );
}

Future<(Map<String, File>, int)> _extractWithExternal({
  required String tool,
  required String workspaceDir,
  required int remainingBytes,
  required List<ArchiveEntry> entries,
  required String Function() nextOrdinalName,
  required List<String> Function(String tempDir) buildArgs,
}) async {
  final expectedByName = <String, ArchiveEntry>{
    for (final entry in entries) entry.name: entry,
  };
  final rawTemp = await Directory(workspaceDir).createTemp('.extract-');
  final tempDir = await rawTemp.resolveSymbolicLinks();
  try {
    final result = await _runBounded(tool, buildArgs(tempDir));
    if (result.exitCode != 0) {
      throw const FormatException('Archive extraction failed');
    }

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
        if (expected.exactSize && stat.size != expected.size) {
          throw const FormatException('Archive file size mismatch');
        }
        if (stat.size > remainingBytes - actualTotal) {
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
    try {
      await Directory(tempDir).delete(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup; parent workspace disposal removes leftovers.
    }
  }
}

Future<({int exitCode, String stdout})> _runBounded(
  String executable,
  List<String> args,
) async {
  final process = await Process.start(
    executable,
    args,
    environment: const {'LC_ALL': 'C'},
    includeParentEnvironment: false,
  );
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
    rethrow;
  } finally {
    timer.cancel();
  }
}

(Map<String, String>, int) _unpackZip(
  String archive,
  String prefix,
  int remaining,
) {
  final input = InputFileStream(archive);
  try {
    final files = <String, ZipFile>{};
    final seen = <String>{};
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
      if (dir) continue;
      final length = entry.uncompressedSize;
      if (length < 0 ||
          entry.compressedSize < 0 ||
          length > remaining - total ||
          length > entry.compressedSize * 500 + 1024 * 1024) {
        throw const FormatException('Patch quota exceeded');
      }
      total += length;
      final file = entry.file!;
      if (file.filename != name || file.uncompressedSize != length) {
        throw const FormatException('ZIP headers disagree');
      }
      files[name] = file;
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
    input.closeSync();
  }
}
