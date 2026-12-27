import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:selkies_dart/selkies_dart.dart';

import '../gstreamer_flutter.dart';
import 'playback_sample.dart';
import 'still_frame_refresh.dart';
import 'stream_transport.dart';

/// WebSocket H.264/Opus transport backed by a native [PacketPlayer].
final class WebSocketStream implements StreamTransport {
  WebSocketStream({required this.frameRate, required this.software});

  final SelkiesFrameRate frameRate;
  final bool software;

  final _ended = Completer<String>();
  final _elapsed = Stopwatch()..start();
  final _decoderWait = Stopwatch();
  late final _still = StillFrameRefresh(_probeStill);

  PacketPlayer? _decoder;
  SelkiesSession? _session;
  Future<void>? _closing;
  bool _closed = false;
  int _acceptedFrames = 0;
  int _decodedFrames = 0;

  @override
  SelkiesControls get controls => _session!.controls;

  @override
  bool get isReady => _session != null && _decoder != null;

  @override
  Widget get video => PacketVideo(player: _decoder!);

  @override
  Future<String> get done => _ended.future;

  @override
  Future<void> open(
    Uri endpoint, {
    required SelkiesConnectionAttempt attempt,
    required SelkiesAuth auth,
    required bool audio,
  }) async {
    final decoder = await PacketPlayer.open(audio: audio, software: software);
    if (_closed) {
      await decoder.close();
      return;
    }
    _decoder = decoder;
    try {
      final stream = await SelkiesSession.connect(
        endpoint,
        attempt: attempt,
        auth: auth,
        audio: audio,
        frameRate: frameRate,
        accept: (packet) {
          if (_closed) return false;
          if (packet is OpusPacket) return decoder.pushAudio(packet.bytes);
          if (!decoder.pushVideo(packet.bytes)) return false;
          final session = _session;
          if (session != null && !software) {
            _still.accepted(
              _elapsed.elapsedMilliseconds,
              presses: session.controls.presses,
              recovering: session.waitingForKeyframe,
            );
          }
          return true;
        },
      );
      if (_closed) {
        stream.close();
        await decoder.close();
        return;
      }
      _session = stream;
      unawaited(stream.done.then(_finish));
    } on Object {
      await close();
      rethrow;
    }
  }

  void _requestFrame(SelkiesSession stream, {bool buffered = false}) {
    final before = stream.keyframeRequests;
    final delay = stream.requestKeyframe(
      afterPress: buffered && _still.afterPress,
    );
    if (buffered && delay != null) _still.retryAfter(delay);
    if (stream.keyframeRequests != before) {
      _still.requested(stream.controls.presses);
    }
  }

  Future<void> _probeStill() async {
    if (_closed) return;
    final stream = _session;
    final decoder = _decoder;
    if (stream == null || decoder == null || stream.waitingForKeyframe) return;
    final accepted = stream.acceptedFrames;
    try {
      final count = await decoder.decodedFrames;
      if (_closed ||
          stream.waitingForKeyframe ||
          stream.acceptedFrames != accepted) {
        return;
      }
      if (_still.needed(
        accepted: accepted,
        decoded: count,
        idleMs: stream.videoIdleMs,
        early: true,
      )) {
        _requestFrame(stream, buffered: true);
      }
    } on Object {
      _finish('The decoder stopped.');
    }
  }

  @override
  Future<({String? status, PlaybackSample? sample})> poll({
    required int elapsedMs,
    required bool includeDiagnostics,
    required String Function(int bytes) formatRate,
  }) async {
    final stream = _session;
    final decoder = _decoder;
    if (stream == null || decoder == null || _closed) {
      return (status: null, sample: null);
    }
    final int count;
    try {
      count = await decoder.decodedFrames;
    } on Object {
      if (!_closed) _finish('The decoder stopped.');
      return (status: null, sample: null);
    }
    if (_closed) return (status: null, sample: null);
    // A static scene may send only one frame. Some decoders need more
    // input before presenting it. Do not time out a healthy still image.
    if (count != _decodedFrames) {
      _decoderWait
        ..stop()
        ..reset();
    } else if (stream.acceptedFrames != _acceptedFrames) {
      _decoderWait.start();
    }
    _decodedFrames = count;
    _acceptedFrames = stream.acceptedFrames;
    if (_decoderWait.elapsed.inSeconds >= 15) {
      _finish('The decoder did not produce video.');
      return (status: null, sample: null);
    }
    final held =
        !software &&
        !stream.waitingForKeyframe &&
        _still.needed(
          accepted: _acceptedFrames,
          decoded: count,
          idleMs: stream.videoIdleMs,
        );
    if (_decoderWait.elapsedMilliseconds >= 500 || held) {
      // A rate-limited early probe remains eligible at a later poll.
      _requestFrame(stream, buffered: held);
    }
    final ({int video, int audio})? depth;
    try {
      depth = includeDiagnostics ? await decoder.queueDepth : null;
    } on Object {
      if (!_closed) _finish('The decoder stopped.');
      return (status: null, sample: null);
    }
    if (_closed) return (status: null, sample: null);
    final queues = depth == null
        ? ''
        : ' · queued V ${depth.video} A ${depth.audio}';
    final sample = count > 0
        ? WebSocketPlaybackSample(
            elapsedMs: elapsedMs,
            width: stream.controls.width,
            height: stream.controls.height,
            receivedBytes: stream.receivedBytes,
            decoder: decoder.decoder,
            decodedFrames: count,
            droppedVideoFrames: stream.droppedVideoFrames,
            rejectedVideoFrames: stream.rejectedVideoFrames,
            skippedDeltaFrames: stream.skippedDeltaFrames,
            maxVideoGapMs: stream.maxVideoGapMs,
            videoIdleMs: stream.videoIdleMs,
            audioPackets: stream.audioPackets,
            droppedAudioPackets: stream.droppedAudioPackets,
            keyframeRequests: stream.keyframeRequests,
            queuedVideo: depth?.video,
            queuedAudio: depth?.audio,
          )
        : null;
    final status =
        '${decoder.decoder} · ${stream.controls.width}×${stream.controls.height} · '
        '$count frames · ${stream.audioPackets} Opus$queues${formatRate(stream.receivedBytes)} · '
        '${stream.droppedPackets} dropped · ${stream.controls.hasInput ? "Control" : "View only"}';
    return (status: status, sample: sample);
  }

  void _finish(String reason) {
    if (!_ended.isCompleted) _ended.complete(reason);
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _still.cancel();
    _finish('Disconnected');
    _session?.close();
    await _decoder?.close();
  }
}
