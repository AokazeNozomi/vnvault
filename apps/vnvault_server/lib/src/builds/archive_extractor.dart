import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'archive_listing.dart';
import 'external_extractor.dart';
import 'zip_extractor.dart';

export 'archive_listing.dart'
    show
        ArchiveEntry,
        maxArchiveEntries,
        parseInnoListing,
        parseSevenZipListing,
        stripSingleWrapperDirectory;
export 'external_extractor.dart' show resolveArchiveTool;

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
  final maxBytes = ratioCap(archiveBytes, remainingBytes);
  if (format == _ArchiveFormat.zip) {
    final result = await Isolate.run(
      () => unpackZip(archive, zipPrefix, remainingBytes, archiveBytes),
    );
    return (
      result.$1.map((name, source) => MapEntry(name, File(source))),
      result.$2,
    );
  }

  if (format == _ArchiveFormat.exe) {
    final innoTool = await resolveArchiveTool(const [
      'innoextract',
    ], override: innoExtractPath);
    if (innoTool != null) {
      final listing = await runBounded(innoTool, [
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
        return extractWithExternal(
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
    if (await hasZipEocd(archive)) {
      final result = await Isolate.run(
        () => unpackZip(archive, zipPrefix, remainingBytes, archiveBytes),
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
  final sevenZip = await resolveArchiveTool(const [
    '7zz',
    '7z',
  ], override: sevenZipPath);
  if (sevenZip == null) {
    throw const FormatException('Archive extractor unavailable');
  }
  final listing = await runBounded(sevenZip, [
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
  return extractWithExternal(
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
