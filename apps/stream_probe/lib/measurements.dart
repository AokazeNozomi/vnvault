import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:gstreamer_flutter/selkies_player.dart';

/// Each recording belongs to a single test connection. The probe never
/// receives a media buffer, controller event or endpoint through this API.
final class ProbeRecording {
  ProbeRecording(
    this.directory, {
    required this.audio,
    this.frameRate = SelkiesFrameRate.fps30,
  });

  static ProbeRecording? fromEnvironment({
    required bool audio,
    SelkiesFrameRate frameRate = SelkiesFrameRate.fps30,
  }) {
    final path = Platform.environment['VNVAULT_PROBE_DIRECTORY'];
    if (path == null || path.isEmpty) return null;
    return ProbeRecording(Directory(path), audio: audio, frameRate: frameRate);
  }

  final Directory directory;
  final bool audio;
  final SelkiesFrameRate frameRate;
  final _samples = Queue<PlaybackSample>();
  static const maxSamples = 2400;
  var _discarded = 0;
  bool _finished = false;

  void add(PlaybackSample sample) {
    if (_finished) return;
    if (_samples.length == maxSamples) {
      _samples.removeFirst();
      _discarded++;
    }
    _samples.add(sample);
  }

  /// Returns null if the session never displayed video. Never replace a file
  /// or quietly write to the working directory when configuration is wrong.
  Future<File?> finish() async {
    if (_finished) return null;
    _finished = true;
    if (_samples.isEmpty) return null;
    if (!directory.isAbsolute || !await directory.exists()) {
      throw const FileSystemException('Choose an existing absolute directory');
    }
    final name = 'probe-${DateTime.now().microsecondsSinceEpoch}.json';
    final file = File.fromUri(directory.uri.resolve(name));
    await file.create(exclusive: true);
    try {
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'audio': audio,
          'requestedFps': frameRate.fps,
          'discardedSamples': _discarded,
          'samples': _samples.toList(),
        }),
        flush: true,
      );
      return file;
    } finally {
      _samples.clear();
    }
  }
}
