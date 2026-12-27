import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import 'archive_listing.dart';
import 'bounded_process.dart';
import 'external_extractor.dart';
import 'zip_extractor.dart';

export 'archive_listing.dart'
    show
        maxArchiveEntries,
        parseInnoListing,
        parseSevenZipListing,
        stripSingleWrapperDirectory;
export 'bounded_process.dart' show resolveArchiveTool;

enum _ArchiveFormat { zip, sevenZip, rar4, rar5, exe }

enum _VolumeScheme { namedPart, numericSplit }

final _namedPartVolumePattern = RegExp(
  r'^(.+)\.part(\d{1,3})\.(exe|rar|zip|7z)$',
  caseSensitive: false,
);
final _numericSplitVolumePattern = RegExp(
  r'^(.+)\.(7z|zip|rar)\.(\d{3})$',
  caseSensitive: false,
);

/// Describes a validated contiguous `1..N` multi-part volume set unpacked from
/// a single-level wrapper ZIP.
typedef MultipartVolumePlan = ({
  List<String> orderedNames,
  String firstName,
  String firstExtension,
});

/// Detects when ALL entries in [entryNames] form strictly one contiguous
/// multi-part archive set (`1..N`) with a shared stem, safe portable names,
/// and no case-insensitive collisions.
MultipartVolumePlan? planMultipartVolumeSet(Iterable<String> entryNames) {
  final names = entryNames.toList();
  if (names.length < 2) return null;
  if (hasCaseInsensitivePathCollision(names)) return null;

  _VolumeScheme? scheme;
  String? stem;
  String? bodyExtension;
  final byPartNumber = <int, ({String name, String extension})>{};

  for (final name in names) {
    if (name.contains('/') || name.contains('\\') || !isPortableName(name)) {
      return null;
    }
    final namedMatch = _namedPartVolumePattern.firstMatch(name);
    final splitMatch = namedMatch == null
        ? _numericSplitVolumePattern.firstMatch(name)
        : null;
    if (namedMatch == null && splitMatch == null) {
      return null;
    }

    final currentScheme = namedMatch != null
        ? _VolumeScheme.namedPart
        : _VolumeScheme.numericSplit;
    final currentStem = (namedMatch?.group(1) ?? splitMatch!.group(1)!)
        .toLowerCase();
    final partNumber = int.parse(namedMatch?.group(2) ?? splitMatch!.group(3)!);
    final extension = (namedMatch?.group(3) ?? splitMatch!.group(2)!)
        .toLowerCase();

    if (partNumber < 1 || byPartNumber.containsKey(partNumber)) {
      return null;
    }
    if (scheme == null) {
      scheme = currentScheme;
      stem = currentStem;
    } else if (scheme != currentScheme || stem != currentStem) {
      return null;
    }

    if (currentScheme == _VolumeScheme.numericSplit) {
      if (bodyExtension == null) {
        bodyExtension = extension;
      } else if (bodyExtension != extension) {
        return null;
      }
    } else if (extension == 'exe') {
      if (partNumber != 1) return null;
    } else {
      if (bodyExtension == null) {
        bodyExtension = extension;
      } else if (bodyExtension != extension) {
        return null;
      }
    }

    byPartNumber[partNumber] = (name: name, extension: extension);
  }

  for (var index = 1; index <= names.length; index++) {
    if (!byPartNumber.containsKey(index)) return null;
  }
  final orderedNames = [
    for (var index = 1; index <= names.length; index++)
      byPartNumber[index]!.name,
  ];
  return (
    orderedNames: orderedNames,
    firstName: orderedNames.first,
    firstExtension: byPartNumber[1]!.extension,
  );
}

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

Future<(Map<String, File>, int)> _extractWithSevenZip({
  required String archive,
  required String workspaceDir,
  required int remainingBytes,
  required int archiveBytes,
  required String Function() nextOrdinalName,
  required String? typeFlag,
  required Set<String> allowedTypes,
  int? expectedVolumeCount,
  String? sevenZipPath,
}) async {
  final sevenZip = await resolveArchiveTool(const [
    '7zz',
    '7z',
  ], override: sevenZipPath);
  if (sevenZip == null) {
    throw const FormatException('Archive extractor unavailable');
  }
  final maxBytes = ratioCap(archiveBytes, remainingBytes);
  final listing = await runBoundedProcess(sevenZip, [
    'l',
    '-slt',
    ?typeFlag,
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
    expectedVolumeCount: expectedVolumeCount,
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
      ?typeFlag,
      '-sccUTF-8',
      '-p-',
      '-o$tempDir',
      '--',
      archive,
    ],
  );
}

Future<(Map<String, File>, int)> _extractMultipartVolumes({
  required Map<String, String> unpackedPaths,
  required int unpackedBytes,
  required MultipartVolumePlan plan,
  required String workspaceDir,
  required int remainingBytes,
  required String Function() nextOrdinalName,
  String? sevenZipPath,
}) async {
  final rawVolumeDir = await Directory(workspaceDir).createTemp('.volumes-');
  final volumeDir = await rawVolumeDir.resolveSymbolicLinks();
  try {
    final stagedPaths = <String, String>{};
    for (final name in plan.orderedNames) {
      final source = File(unpackedPaths[name]!);
      final target = path.join(volumeDir, name);
      await source.rename(target);
      stagedPaths[name] = target;
    }
    final firstPath = stagedPaths[plan.firstName]!;
    final isNumericSplit = _numericSplitVolumePattern.hasMatch(plan.firstName);
    final (typeFlag, allowedTypes) = switch (plan.firstExtension) {
      '7z' => (isNumericSplit ? null : '-t7z', const {'7z'}),
      'zip' => (isNumericSplit ? null : '-tzip', const {'zip'}),
      'rar' => switch (await _detectFormat(firstPath)) {
        _ArchiveFormat.rar4 => (isNumericSplit ? null : '-trar', const {'Rar'}),
        _ArchiveFormat.rar5 => (
          isNumericSplit ? null : '-trar5',
          const {'Rar5'},
        ),
        _ => throw const FormatException('Unsupported archive format'),
      },
      'exe' => (null, const {'7z', 'Rar', 'Rar5', 'zip'}),
      _ => throw const FormatException('Unsupported archive format'),
    };
    return await _extractWithSevenZip(
      archive: firstPath,
      workspaceDir: workspaceDir,
      remainingBytes: remainingBytes,
      archiveBytes: unpackedBytes,
      nextOrdinalName: nextOrdinalName,
      typeFlag: typeFlag,
      allowedTypes: allowedTypes,
      expectedVolumeCount: isNumericSplit ? plan.orderedNames.length : null,
      sevenZipPath: sevenZipPath,
    );
  } finally {
    try {
      await Directory(volumeDir).delete(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup; parent workspace disposal removes leftovers.
    }
    for (final sourcePath in unpackedPaths.values) {
      final leftover = File(sourcePath);
      try {
        if (await leftover.exists()) await leftover.delete();
      } on FileSystemException {
        // Ignore already-renamed volume files.
      }
    }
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
    final volumePlan = planMultipartVolumeSet(result.$1.keys);
    if (volumePlan != null) {
      return _extractMultipartVolumes(
        unpackedPaths: result.$1,
        unpackedBytes: result.$2,
        plan: volumePlan,
        workspaceDir: workspaceDir,
        remainingBytes: remainingBytes,
        nextOrdinalName: nextOrdinalName,
        sevenZipPath: sevenZipPath,
      );
    }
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
      final listing = await runBoundedProcess(innoTool, [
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
  return _extractWithSevenZip(
    archive: archive,
    workspaceDir: workspaceDir,
    remainingBytes: remainingBytes,
    archiveBytes: archiveBytes,
    nextOrdinalName: nextOrdinalName,
    typeFlag: typeFlag,
    allowedTypes: allowedTypes,
    sevenZipPath: sevenZipPath,
  );
}
