/// A snapshot for an explicitly enabled measurement consumer. Counters are
/// cumulative for this attachment. Missing native counters stay null.
///
/// WebSocket bytes include binary protocol headers. WebRTC reports inbound
/// RTP payload bytes. Neither value includes the full Wi-Fi overhead.
final class PlaybackSample {
  const PlaybackSample({
    required this.elapsedMs,
    required this.webRtc,
    required this.width,
    required this.height,
    required this.receivedBytes,
    required this.decoder,
    required this.decodedFrames,
    required this.droppedVideoFrames,
    this.rejectedVideoFrames,
    this.skippedDeltaFrames,
    this.maxVideoGapMs,
    this.videoIdleMs,
    this.audioPackets,
    this.droppedAudioPackets,
    this.queuedVideo,
    this.queuedAudio,
    this.keyframeRequests,
    this.concealedSamples,
  });

  final int elapsedMs;
  final bool webRtc;
  final int width, height;
  final String? decoder;
  final int? receivedBytes, decodedFrames;

  /// WebSocket frames rejected before decode, or WebRTC framesDropped.
  final int? droppedVideoFrames;

  /// WebSocket drops split by appsrc rejection and keyframe recovery.
  final int? rejectedVideoFrames, skippedDeltaFrames;

  /// Longest completed frame arrival gap and current time without a frame.
  /// Healthy still scenes can increase both values.
  final int? maxVideoGapMs, videoIdleMs;

  /// WebSocket only. Queue depths are sampled, not cumulative.
  final int? audioPackets, droppedAudioPackets;
  final int? queuedVideo, queuedAudio, keyframeRequests;

  /// WebRTC inbound RTP audio, if reported.
  final int? concealedSamples;

  Map<String, Object?> toJson() => {
    'elapsedMs': elapsedMs,
    'transport': webRtc ? 'webrtc' : 'websocket',
    'width': width,
    'height': height,
    'decoder': decoder,
    'receivedBytes': receivedBytes,
    'decodedFrames': decodedFrames,
    'droppedVideoFrames': droppedVideoFrames,
    if (webRtc)
      'concealedSamples': concealedSamples
    else ...{
      'rejectedVideoFrames': rejectedVideoFrames,
      'skippedDeltaFrames': skippedDeltaFrames,
      'maxVideoGapMs': maxVideoGapMs,
      'videoIdleMs': videoIdleMs,
      'audioPackets': audioPackets,
      'droppedAudioPackets': droppedAudioPackets,
      'queuedVideo': queuedVideo,
      'queuedAudio': queuedAudio,
      'keyframeRequests': keyframeRequests,
    },
  };
}
