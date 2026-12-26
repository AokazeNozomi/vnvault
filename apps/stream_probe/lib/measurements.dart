import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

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

/// Reduce one connection to transport-specific metrics. Never substitute a
/// missing native counter with zero or count across a native counter reset.
Map<String, Object?> summarize(
  Map<String, Object?> trace, {
  Map<String, Object?>? observations,
}) {
  final raw = trace['samples'];
  if (trace['version'] != 1 ||
      trace['audio'] is! bool ||
      raw is! List<Object?> ||
      raw.length < 2 ||
      raw.any((s) => s is! Map<String, Object?>)) {
    throw const FormatException('Expected at least two version 1 samples');
  }
  final samples = raw.cast<Map<String, Object?>>();
  final requested = trace['requestedFps'];
  if (trace.containsKey('requestedFps') &&
      (requested is! int || !const {30, 60}.contains(requested))) {
    throw const FormatException('Expected a 30 or 60 fps request');
  }
  final first = samples.first;
  final transport = first['transport'];
  if (transport != 'webrtc' && transport != 'websocket') {
    throw const FormatException('Unknown transport');
  }
  var previous = -1;
  for (final sample in samples) {
    final elapsed = sample['elapsedMs'];
    if (elapsed is! int ||
        elapsed <= previous ||
        sample['transport'] != transport ||
        sample['width'] != first['width'] ||
        sample['height'] != first['height'] ||
        sample['width'] is! int ||
        sample['height'] is! int) {
      throw const FormatException('Expected one fixed-size, ordered recording');
    }
    previous = elapsed;
  }

  final duration = previous - (first['elapsedMs']! as int);
  int? delta(String key) {
    var last = -1;
    for (final sample in samples) {
      final value = sample[key];
      if (value is! int || value < last || value < 0) return null;
      last = value;
    }
    return last - (first[key]! as int);
  }

  int? peak(String key) {
    final values = samples.map((s) => s[key]).whereType<int>();
    return values.isEmpty ? null : values.reduce(max);
  }

  final bytes = delta('receivedBytes');
  final frames = delta('decodedFrames');
  return {
    'transport': transport,
    'audioRequested': trace['audio'],
    'requestedFps': requested,
    'width': first['width'],
    'height': first['height'],
    'decoder': samples.last['decoder'],
    'samples': samples.length,
    'discardedSamples': trace['discardedSamples'],
    'firstVideoSampleMs': trace['discardedSamples'] == 0
        ? first['elapsedMs']
        : null,
    'sampleWindowMs': duration,
    'meanKbps': bytes == null ? null : bytes * 8 / duration,
    'decodedFrames': frames,
    'meanDecodedFps': frames == null ? null : frames * 1000 / duration,
    'droppedVideoFrames': delta('droppedVideoFrames'),
    if (transport == 'websocket') ...{
      'rejectedVideoFrames': delta('rejectedVideoFrames'),
      'skippedDeltaFrames': delta('skippedDeltaFrames'),
      'maxVideoGapMs': peak('maxVideoGapMs'),
      'peakVideoIdleMs': peak('videoIdleMs'),
      'droppedAudioPackets': delta('droppedAudioPackets'),
      'audioPackets': delta('audioPackets'),
      'peakQueuedVideo': peak('queuedVideo'),
      'peakQueuedAudio': peak('queuedAudio'),
      'keyframeRequests': delta('keyframeRequests'),
    } else
      'concealedSamples': delta('concealedSamples'),
    'external': observations == null
        ? null
        : _measure(observations, audio: trace['audio'] == true),
  };
}

Map<String, Object> _measure(Map<String, Object?> data, {required bool audio}) {
  List<num> series(String key) {
    final values = data[key];
    if (values is! List<Object?> ||
        values.length < 2 ||
        values.any((v) => v is! num || !v.isFinite)) {
      throw FormatException('Expected two or more measurements for $key');
    }
    return values.cast<num>().toList();
  }

  num reading(String key) {
    final n = data[key];
    if (n is! num || !n.isFinite) throw FormatException('Invalid $key');
    return n;
  }

  final scene = data['scene'];
  final signal = reading('signalDbm');
  final watts = reading('watts');
  final refresh = reading('refreshHz');
  final delays = series('inputToDisplayMs')..sort();
  if (scene is! String ||
      !{'static', 'scroll', 'transition', 'movie'}.contains(scene) ||
      signal > 0 ||
      watts < 0 ||
      refresh <= 0 ||
      delays.first < 0) {
    throw const FormatException('Invalid test conditions or observations');
  }
  final middle = delays.length ~/ 2;
  final p95 = delays[(delays.length * 0.95).ceil() - 1];
  final metrics = <String, Object>{
    'scene': scene,
    'signalDbm': signal,
    'watts': watts,
    'refreshHz': refresh,
    'inputSamples': delays.length,
    'medianInputMs': delays.length.isOdd
        ? delays[middle]
        : (delays[middle - 1] + delays[middle]) / 2,
    'p95InputMs': p95,
    'withinInputBudget': p95 <= 100,
  };
  if (!audio) {
    if (const [
      'opusMs',
      'avOffsetMs',
      'audioInterruptions',
    ].any(data.containsKey)) {
      throw const FormatException('Audio measurements on a video-only run');
    }
    return metrics;
  }
  final frame = reading('opusMs');
  final interruptions = reading('audioInterruptions');
  final offsets = series('avOffsetMs');
  if ((frame != 5 && frame != 10) ||
      interruptions is! int ||
      interruptions < 0) {
    throw const FormatException('Invalid audio observations');
  }
  final maxOffset = offsets.map((n) => n.abs()).reduce(max);
  return {
    ...metrics,
    'opusMs': frame,
    'maxAbsOffsetMs': maxOffset,
    'offsetChangeMs': offsets.last - offsets.first,
    'audioInterruptions': interruptions,
    'withinOffsetBudget': maxOffset <= 50,
  };
}
