import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../filesystem/build_paths.dart';
import '../filesystem/safe_filesystem.dart';
import 'archives/archive_extractor.dart';

/// Ordered overlays are chosen by the library operator. A set can pin a known
/// base release by SHA-256 before any layer is applied.
class PatchPlan {
  PatchPlan(this.layers, this.requiredFiles);
  final List<String> layers;
  final Map<String, String> requiredFiles;

  static bool isArchive(String name) =>
      patchArchiveExtensions.contains(path.extension(name).toLowerCase());

  static bool isRecipe(String name) =>
      name.toLowerCase().endsWith(patchRecipeExtension);

  static Future<PatchPlan> load(
    String root,
    String folder,
    String patch,
  ) async {
    if (!isRecipe(patch)) return PatchPlan([patch], {});
    final file = File(
      await checkedPath(root, '$folder/$patch', FileSystemEntityType.file),
    );
    if (await file.length() > 65536) {
      throw const FormatException('Patch set is too large');
    }
    final recipe = jsonDecode(await file.readAsString());
    if (recipe is! Map<String, dynamic> ||
        recipe.keys.any((k) => k != 'layers' && k != 'requires')) {
      throw const FormatException('Invalid patch set');
    }
    final layers = (recipe['layers'] as List<dynamic>).cast<String>().toList();
    final required = (recipe['requires'] as Map<String, dynamic>? ?? {})
        .cast<String, String>();
    if (layers.isEmpty ||
        layers.length > 16 ||
        layers.toSet().length != layers.length ||
        layers.any((s) => !isPortableName(s) || isRecipe(s)) ||
        required.entries.any(
          (e) => !isPortablePath(e.key) || !isSha256Hex(e.value),
        )) {
      throw const FormatException('Invalid patch set');
    }
    return PatchPlan(layers, required);
  }

  Future<void> verify(
    String root,
    String folder,
    Map<String, File> base,
  ) async {
    for (final entry in requiredFiles.entries) {
      if (!base.containsKey(entry.key)) {
        throw const FormatException('Missing required base file');
      }
      final resolved = await checkedPath(
        root,
        '$folder/${entry.key}',
        FileSystemEntityType.file,
      );
      final digest = await sha256.bind(File(resolved).openRead()).single;
      if (digest.toString() != entry.value) {
        throw const FormatException('Incompatible base release');
      }
    }
  }
}

/// Only generated ordinal names ever reach the temporary filesystem.
/// Paths supplied by an archive are manifest names, never extraction destinations.
class PatchWorkspace {
  PatchWorkspace({
    this.tempParent,
    this.xdelta3Path,
    this.maxBytes = maxPatchBytes,
  });
  final Directory? tempParent;
  final String? xdelta3Path;
  final int maxBytes;
  Directory? directory;
  int bytes = 0;
  int _deltas = 0;
  int _archives = 0;
  int _files = 0;

  Future<Directory> _open() async {
    final parent = tempParent ?? Directory.systemTemp;
    final prefix = tempParent == null ? 'vnvault-patch-' : '.vnvault-patch-';
    final created = directory ?? await parent.createTemp(prefix);
    return directory = Directory(await created.resolveSymbolicLinks());
  }

  Future<Map<String, File>> extract(
    String archive, {
    String? sevenZipPath,
    String? innoExtractPath,
  }) async {
    if (await File(archive).length() > maxBytes) {
      throw const FormatException('Patch too large');
    }
    final workspaceDir = (await _open()).path;
    final zipPrefix = path.join(workspaceDir, 'zip-${_archives++}');
    final remaining = maxBytes - bytes;
    final result = await extractArchive(
      archive: archive,
      workspaceDir: workspaceDir,
      zipPrefix: zipPrefix,
      remainingBytes: remaining,
      nextOrdinalName: () => 'arch-${_files++}',
      sevenZipPath: sevenZipPath,
      innoExtractPath: innoExtractPath,
    );
    bytes += result.$2;
    return result.$1;
  }

  /// Disable xdelta's automatic external decompression and recompression.
  Future<File> applyDelta(File original, File delta) async {
    final tool = await resolveArchiveTool(const [
      'xdelta3',
    ], override: xdelta3Path);
    if (tool == null) {
      throw const FormatException('xdelta3 unavailable');
    }
    final output = File(path.join((await _open()).path, 'delta-${_deltas++}'));
    final process = await Process.start(tool, [
      '-d',
      '-D',
      '-R',
      '-c',
      '-s',
      original.absolute.path,
      delta.absolute.path,
    ], includeParentEnvironment: false);
    unawaited(process.stdin.close());
    unawaited(process.stderr.drain<void>());
    var processExited = false;
    final timeout = Timer(
      const Duration(minutes: 5),
      () => process.kill(ProcessSignal.sigkill),
    );
    final sink = output.openWrite();
    try {
      await sink.addStream(
        process.stdout.map((chunk) {
          bytes += chunk.length;
          if (bytes > maxBytes) {
            throw const FormatException('Patch quota exceeded');
          }
          return chunk;
        }),
      );
      final exitCode = await process.exitCode;
      processExited = true;
      if (exitCode != 0) {
        throw const FormatException('Delta failed');
      }
      return output;
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
      if (!processExited) {
        await process.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => -9,
        );
        processExited = true;
      }
      rethrow;
    } finally {
      timeout.cancel();
      await sink.close();
    }
  }

  Future<void> dispose() async {
    final dir = directory;
    if (dir == null) return;
    directory = null;
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // A transfer can still have a file open when the cache is rotated.
    }
  }
}
