import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_client/validation.dart';

import '../../filesystem/safe_filesystem.dart';
import 'archive_listing.dart';
import 'bounded_process.dart';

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

Future<(Map<String, File>, int)> extractWithExternal({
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
  Future<void>? inFlight;
  var stopped = false;
  var quotaExceeded = false;
  var monitorUnreadable = false;

  Future<void> stopMonitor() async {
    stopped = true;
    monitor?.cancel();
    monitor = null;
    final active = inFlight;
    if (active != null) {
      await active;
    }
  }

  try {
    final result = await runBoundedProcess(
      tool,
      buildArgs(tempDir),
      onStarted: (process) {
        monitor = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (stopped ||
              inFlight != null ||
              quotaExceeded ||
              monitorUnreadable) {
            return;
          }
          inFlight = () async {
            try {
              final usage = await measureDirectory(tempDir);
              if (stopped) return;
              if (usage.unreadable) {
                monitorUnreadable = true;
                process.kill(ProcessSignal.sigkill);
              } else if (usage.bytes > liveMaxBytes ||
                  usage.count > maxArchiveEntries) {
                quotaExceeded = true;
                process.kill(ProcessSignal.sigkill);
              }
            } on FileSystemException {
              // Ignore transient errors while tempDir is being torn down.
            } finally {
              inFlight = null;
            }
          }();
        });
      },
    );
    await stopMonitor();
    if (monitorUnreadable) {
      throw const FormatException('Unreadable archive directory');
    }
    if (quotaExceeded) {
      throw const FormatException('Patch quota exceeded');
    }
    if (result.exitCode != 0) {
      throw const FormatException('Archive extraction failed');
    }
    await restoreOwnerPermissions(tempDir);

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
        if (!isPortablePath(rel) || found.containsKey(rel)) {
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
    await stopMonitor();
    await restoreOwnerPermissions(tempDir);
    try {
      await Directory(tempDir).delete(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup; parent workspace disposal removes leftovers.
    }
  }
}
