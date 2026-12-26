import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:stream_probe/measurements.dart';

PlaybackSample _sample(int tick, {bool rtc = false}) => rtc
    ? WebRtcPlaybackSample(
        elapsedMs: tick * 500,
        width: 1280,
        height: 800,
        receivedBytes: tick * 1000,
        decoder: null,
        decodedFrames: tick * 15,
        droppedVideoFrames: tick,
      )
    : WebSocketPlaybackSample(
        elapsedMs: tick * 500,
        width: 1280,
        height: 800,
        receivedBytes: tick * 1000,
        decoder: 'vah264dec',
        decodedFrames: tick * 15,
        droppedVideoFrames: tick,
        rejectedVideoFrames: tick ~/ 2,
        skippedDeltaFrames: tick - tick ~/ 2,
        maxVideoGapMs: tick == 1 ? null : tick * 50,
        videoIdleMs: tick == 2 ? 90 : 5,
        droppedAudioPackets: 0,
        queuedAudio: tick,
        queuedVideo: 2,
        keyframeRequests: 1,
        audioPackets: tick * 50,
      );

Map<String, Object> _trace({bool rtc = false}) => {
  'version': 1,
  'audio': true,
  'discardedSamples': 0,
  'samples': [for (var i = 1; i <= 3; i++) _sample(i, rtc: rtc).toJson()],
};

void main() {
  test(
    'recording is bounded and closed before further frames arrive',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'vnvault-measurements-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final recording = ProbeRecording(dir, audio: false);
      for (var i = 1; i <= ProbeRecording.maxSamples + 3; i++) {
        recording.add(_sample(i));
      }
      final result = recording.finish();
      recording.add(_sample(10000));
      final file = (await result)!;
      expect(await recording.finish(), isNull);
      expect(dir.listSync(), hasLength(1));
      final json =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      expect(json['discardedSamples'], 3);
      final summary = summarize(json);
      expect(summary['samples'], ProbeRecording.maxSamples);
      expect(summary['firstVideoSampleMs'], isNull);
      expect(summary['external'], isNull);
      expect(summary['audioRequested'], isFalse);
      expect(summary['requestedFps'], 30);
      expect(summary['meanDecodedFps'], 30);
      expect(summary['peakQueuedAudio'], ProbeRecording.maxSamples + 3);
      expect(summary['meanKbps'], 16);
    },
  );

  test('requested rate stays independent of actual decode rate', () async {
    final dir = await Directory.systemTemp.createTemp('vnvault-rate-');
    addTearDown(() => dir.delete(recursive: true));
    final recording =
        ProbeRecording(dir, audio: false, frameRate: SelkiesFrameRate.fps60)
          ..add(_sample(1))
          ..add(_sample(2));
    final file = (await recording.finish())!;
    final trace = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    final report = summarize(trace);
    expect(report['requestedFps'], 60);
    expect(report['meanDecodedFps'], 30);
    for (final invalid in [null, '60', 60.0, 120, -1]) {
      trace['requestedFps'] = invalid;
      expect(() => summarize(trace), throwsFormatException);
    }
  });

  test('legacy traces and missing or reset counters stay unknown', () {
    final trace = _trace();
    final samples = trace['samples']! as List<Map<String, Object?>>;
    for (final sample in samples) {
      sample
        ..remove('rejectedVideoFrames')
        ..remove('skippedDeltaFrames')
        ..remove('maxVideoGapMs')
        ..remove('videoIdleMs');
    }
    final report = summarize(trace);
    expect(report['requestedFps'], isNull);
    expect(report['droppedVideoFrames'], 2);
    expect(report['rejectedVideoFrames'], isNull);
    expect(report['skippedDeltaFrames'], isNull);
    expect(report['maxVideoGapMs'], isNull);
    expect(report['peakVideoIdleMs'], isNull);
    for (final value in [null, 0]) {
      samples[1]['decodedFrames'] = value;
      expect(summarize(trace)['meanDecodedFps'], isNull);
    }
  });

  test('WebSocket drop causes use deltas and receive gaps use maxima', () {
    final trace = _trace();
    final report = summarize(trace);
    expect(report['droppedVideoFrames'], 2);
    expect(report['rejectedVideoFrames'], 1);
    expect(report['skippedDeltaFrames'], 1);
    expect(report['maxVideoGapMs'], 150);
    expect(report['peakVideoIdleMs'], 90);
    final samples = trace['samples']! as List<Map<String, Object?>>;
    samples.last['rejectedVideoFrames'] = 0;
    samples.last['skippedDeltaFrames'] = null;
    expect(summarize(trace)['rejectedVideoFrames'], isNull);
    expect(summarize(trace)['skippedDeltaFrames'], isNull);
  });

  test('an empty or misconfigured recording cannot create a file', () async {
    final recording = ProbeRecording(Directory('.'), audio: true);
    expect(await recording.finish(), isNull);
    recording.add(_sample(1));
    expect(await recording.finish(), isNull);
    final invalid = ProbeRecording(Directory('.'), audio: true)
      ..add(_sample(1));
    await expectLater(invalid.finish(), throwsA(isA<FileSystemException>()));
  });

  test('reports only available counters and detects a native reset', () {
    final trace = _trace(rtc: true);
    final samples = trace['samples']! as List<Map<String, Object?>>;
    samples[1]['receivedBytes'] = 0;
    samples[2]['receivedBytes'] = 5000;
    final report = summarize(trace);
    expect(report['firstVideoSampleMs'], 500);
    expect(report['meanKbps'], isNull);
    expect(report['decoder'], isNull);
    expect(report['concealedSamples'], isNull);
    expect(report['droppedVideoFrames'], 2);
    expect(report['decodedFrames'], 30);
    expect(report, isNot(contains('peakQueuedVideo')));
    for (final key in [
      'rejectedVideoFrames',
      'skippedDeltaFrames',
      'maxVideoGapMs',
      'videoIdleMs',
    ]) {
      expect(samples.first, isNot(contains(key)));
      expect(report, isNot(contains(key)));
    }
    expect(report, isNot(contains('peakVideoIdleMs')));
    expect(report['external'], isNull);
  });

  test('external metrics use signed offset change and nearest-rank p95', () {
    final external = <String, Object>{
      'scene': 'scroll',
      'opusMs': 5,
      'signalDbm': -60,
      'watts': 15,
      'refreshHz': 60,
      'audioInterruptions': 1,
      'inputToDisplayMs': [for (var i = 20; i > 0; i--) i * 5],
      'avOffsetMs': [2, -55, -4],
    };
    final result = summarize(_trace(), observations: external);
    final metrics = result['external']! as Map<String, Object>;
    expect(metrics['medianInputMs'], 52.5);
    expect(metrics['p95InputMs'], 95);
    expect(metrics['maxAbsOffsetMs'], 55);
    expect(metrics['offsetChangeMs'], -6);
    expect(metrics['withinInputBudget'], isTrue);
    expect(metrics['withinOffsetBudget'], isFalse);
    expect(result['keyframeRequests'], 0);
    expect(result['peakQueuedVideo'], 2);
    external['inputToDisplayMs'] = [-1, 2];
    expect(
      () => summarize(_trace(), observations: external),
      throwsFormatException,
    );
  });

  test('a video-only run cannot claim audio measurements', () {
    final trace = _trace()..['audio'] = false;
    final observations = <String, Object>{
      'scene': 'static',
      'signalDbm': -60,
      'watts': 12,
      'refreshHz': 60,
      'inputToDisplayMs': [32, 105, 77],
    };
    final report = summarize(trace, observations: observations);
    final metrics = report['external']! as Map<String, Object>;
    expect(metrics['medianInputMs'], 77);
    expect(metrics['p95InputMs'], 105);
    expect(metrics['withinInputBudget'], isFalse);
    expect(metrics, isNot(contains('withinOffsetBudget')));
    observations['audioInterruptions'] = 0;
    expect(
      () => summarize(trace, observations: observations),
      throwsFormatException,
    );
  });

  test('rejects unordered, mixed transport and size-changing sessions', () {
    for (final bad in [
      {'elapsedMs': 500},
      {'transport': 'webrtc'},
      {'width': 1920},
    ]) {
      final trace = _trace();
      final samples = trace['samples']! as List<Map<String, Object?>>;
      samples[1].addAll(bad);
      expect(() => summarize(trace), throwsFormatException);
    }
  });
}
