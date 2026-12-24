import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'paths.dart';

/// Ordered overlays are chosen by the library operator. A set can pin a known
/// base release by SHA-256 before any layer is applied.
class PatchPlan {
  PatchPlan(this.layers, this.requiredFiles);
  final List<String> layers;
  final Map<String, String> requiredFiles;

  static bool isArchive(String name) =>
      const {'.zip', '.exe'}.contains(path.extension(name).toLowerCase());

  static bool isRecipe(String name) => name.toLowerCase().endsWith('.vvpatch');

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
        layers.any((s) => !portableName(s) || isRecipe(s)) ||
        required.entries.any(
          (e) =>
              !portablePath(e.key) ||
              !RegExp(r'^[0-9a-f]{64}$').hasMatch(e.value),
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
/// Paths supplied by a ZIP are manifest names, never extraction destinations.
class PatchWorkspace {
  Directory? directory;
  int bytes = 0;
  int _deltas = 0;
  int _archives = 0;

  Future<Directory> _open() async {
    final created =
        directory ?? await Directory.systemTemp.createTemp('vnvault-patch-');
    return directory = Directory(await created.resolveSymbolicLinks());
  }

  Future<Map<String, File>> extract(String archive) async {
    if (await File(archive).length() > maxPatchBytes) {
      throw const FormatException('Patch too large');
    }
    final output = path.join((await _open()).path, 'zip-${_archives++}');
    final remaining = maxPatchBytes - bytes;
    final result = await Isolate.run(() => _unpack(archive, output, remaining));
    bytes += result.$2;
    return result.$1.map((name, source) => MapEntry(name, File(source)));
  }

  static (Map<String, String>, int) _unpack(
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
            seen.length > 20000) {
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

  /// Disable xdelta's automatic external decompression and recompression.
  Future<File> applyDelta(File original, File delta) async {
    final output = File(path.join((await _open()).path, 'delta-${_deltas++}'));
    final process = await Process.start('xdelta3', [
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
    final timeout = Timer(
      const Duration(minutes: 5),
      () => process.kill(ProcessSignal.sigkill),
    );
    final sink = output.openWrite();
    try {
      await sink.addStream(
        process.stdout.map((chunk) {
          bytes += chunk.length;
          if (bytes > maxPatchBytes) {
            throw const FormatException('Patch quota exceeded');
          }
          return chunk;
        }),
      );
      if (await process.exitCode != 0) {
        throw const FormatException('Delta failed');
      }
      return output;
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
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
