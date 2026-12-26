import 'dart:convert';
import 'dart:io';

import 'package:stream_probe/measurements.dart';

Future<Map<String, Object?>> _read(File file) async {
  final contents = jsonDecode(await file.readAsString());
  if (contents is! Map<String, Object?>) {
    throw const FormatException('Expected a JSON object');
  }
  return contents;
}

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) {
    stderr.writeln(
      'Usage: dart run tool/compare.dart trace.json [trace.json …]',
    );
    exitCode = 64;
    return;
  }
  for (final (index, path) in arguments.indexed) {
    try {
      final observations = File('$path.observations.json');
      final summary = summarize(
        await _read(File(path)),
        observations: await observations.exists()
            ? await _read(observations)
            : null,
      );
      stdout.writeln(jsonEncode({'run': index + 1, ...summary}));
    } on FormatException {
      // Avoid echoing arbitrary file contents or absolute user paths.
      stderr.writeln('Run ${index + 1} has invalid or insufficient data.');
      exitCode = 65;
    } on FileSystemException {
      stderr.writeln('Run ${index + 1} could not be read.');
      exitCode = 66;
    }
  }
}
