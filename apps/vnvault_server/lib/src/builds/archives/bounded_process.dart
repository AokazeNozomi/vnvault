import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

const _maxListingBytes = 64 * 1024 * 1024;
const defaultBoundedProcessTimeout = Duration(minutes: 2);

/// Resolve an external tool from an explicit override, standard POSIX paths,
/// or PATH entries without passing the parent environment to children.
Future<String?> resolveArchiveTool(
  List<String> candidates, {
  String? override,
}) async {
  if (override != null && override.isNotEmpty) {
    return await File(override).exists() ? override : null;
  }
  final pathEnv = Platform.environment['PATH'] ?? '';
  final separator = Platform.isWindows ? ';' : ':';
  final directories = <String>[
    if (!Platform.isWindows) ...['/usr/bin', '/usr/local/bin', '/bin'],
    ...pathEnv.split(separator).where((entry) => entry.isNotEmpty),
  ];
  for (final name in candidates) {
    final executable =
        Platform.isWindows && !name.toLowerCase().endsWith('.exe')
        ? '$name.exe'
        : name;
    for (final directory in directories) {
      final candidate = File(path.join(directory, executable));
      if (await candidate.exists()) return candidate.path;
    }
  }
  return null;
}

/// Runs a subprocess with a scrubbed environment, bounded stdout buffering,
/// timeout enforcement, and guaranteed kill + exit await on failure.
Future<({int exitCode, String stdout})> runBoundedProcess(
  String executable,
  List<String> arguments, {
  Duration timeout = defaultBoundedProcessTimeout,
  int maxStdoutBytes = _maxListingBytes,
  String timeoutMessage = 'Archive extraction timed out',
  String overflowMessage = 'Archive listing too large',
  void Function(Process process)? onStarted,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    environment: const {'LC_ALL': 'C'},
    includeParentEnvironment: false,
  );
  onStarted?.call(process);
  unawaited(process.stdin.close());
  unawaited(process.stderr.drain<void>());
  var timedOut = false;
  var overflow = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });
  final buffer = BytesBuilder(copy: false);
  try {
    await for (final chunk in process.stdout) {
      if (buffer.length + chunk.length > maxStdoutBytes) {
        overflow = true;
        process.kill(ProcessSignal.sigkill);
        break;
      }
      buffer.add(chunk);
    }
    final exitCode = await process.exitCode;
    if (timedOut) {
      throw FormatException(timeoutMessage);
    }
    if (overflow) {
      throw FormatException(overflowMessage);
    }
    return (exitCode: exitCode, stdout: utf8.decode(buffer.takeBytes()));
  } catch (_) {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => -9,
    );
    rethrow;
  } finally {
    timer.cancel();
  }
}
