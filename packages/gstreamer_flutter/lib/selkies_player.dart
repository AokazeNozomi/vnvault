import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'gstreamer_flutter.dart';
import 'src/playback_sample.dart';
import 'src/remote_input.dart';
import 'src/still_frame_refresh.dart';
import 'src/web_rtc.dart';

export 'package:selkies_dart/selkies_dart.dart' show SelkiesFrameRate;

export 'src/playback_sample.dart' show PlaybackSample;
export 'src/remote_input.dart' show RemoteInput;

/// Mount inside a bounded area. Use a new key when switching session or transport.
/// WebRTC requires a host already serving that transport. No automatic switching.
class SelkiesPlayer extends StatefulWidget {
  const SelkiesPlayer({
    super.key,
    required this.endpoint,
    required this.onDisconnected,
    this.token = '',
    this.username = '',
    this.password = '',
    this.webRtc = false,
    this.software = false,
    this.audio = true,
    this.reserveSelect = false,
    this.frameRate = SelkiesFrameRate.fps30,
    this.onStatus,
    this.onSample,
  });
  final Uri endpoint;
  final String token;
  final String username;
  final String password;
  final bool webRtc;
  final bool software;
  final bool audio;

  /// The enclosing application uses the controller's Back/Select button.
  final bool reserveSelect;

  final SelkiesFrameRate frameRate;
  final ValueChanged<String> onDisconnected;
  final ValueChanged<String>? onStatus;

  /// Optional diagnostics at most twice per second, without media, input,
  /// credentials or endpoint information. No samples are retained here.
  final ValueChanged<PlaybackSample>? onSample;

  @override
  State<SelkiesPlayer> createState() => _SelkiesPlayerState();
}

class _SelkiesPlayerState extends State<SelkiesPlayer>
    with WidgetsBindingObserver {
  final _attempt = SelkiesConnectionAttempt();
  SelkiesSession? _session;
  PacketPlayer? _decoder;
  RtcStream? _rtc;
  Timer? _stats;
  bool _stopped = false;
  bool _polling = false;
  int _bytes = 0;
  final _interval = Stopwatch()..start();
  final _elapsed = Stopwatch()..start();
  final _decoderWait = Stopwatch();
  late final _still = StillFrameRefresh(_probeStill);
  int _acceptedFrames = 0, _decodedFrames = 0;

  String _rate(int bytes) {
    final elapsed = _interval.elapsedMilliseconds;
    final delta = bytes - _bytes;
    _bytes = bytes;
    _interval.reset();
    if (delta < 0 || elapsed == 0) return '';
    return ' · ${(delta * 8 / elapsed).round()} kb/s';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_connect());
  }

  Future<void> _connect() async {
    try {
      if (widget.webRtc) {
        final rtc = RtcStream(frameRate: widget.frameRate);
        _rtc = rtc;
        await rtc.open(
          widget.endpoint,
          attempt: _attempt,
          token: widget.token,
          username: widget.username,
          password: widget.password,
          audio: widget.audio,
        );
        if (_stopped) return;
        setState(() {});
        _stats = Timer.periodic(
          const Duration(milliseconds: 500),
          (_) => _refresh(),
        );
        await _stop(await rtc.done);
        return;
      }
      final decoder = await PacketPlayer.open(
        audio: widget.audio,
        software: widget.software,
      );
      if (_stopped) {
        await decoder.close();
        return;
      }
      _decoder = decoder;
      final stream = await SelkiesSession.connect(
        widget.endpoint,
        attempt: _attempt,
        token: widget.token,
        username: widget.username,
        password: widget.password,
        audio: widget.audio,
        frameRate: widget.frameRate,
        accept: (packet) {
          if (_stopped) return false;
          if (packet is OpusPacket) return decoder.pushAudio(packet.bytes);
          if (!decoder.pushVideo(packet.bytes)) return false;
          final session = _session;
          if (session != null && !widget.software) {
            _still.accepted(
              _elapsed.elapsedMilliseconds,
              presses: session.controls.presses,
              recovering: session.waitingForKeyframe,
            );
          }
          return true;
        },
      );
      if (_stopped) {
        stream.close();
        return;
      }
      setState(() => _session = stream);
      _stats = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _refresh(),
      );
      await _stop(await stream.done);
    } on Object {
      await _stop(
        'Could not start playback. Check the endpoint, credentials and decoder.',
      );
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
    if (_stopped) return;
    final stream = _session!;
    if (stream.waitingForKeyframe) return;
    final accepted = stream.acceptedFrames;
    try {
      final count = await _decoder!.decodedFrames;
      if (_stopped ||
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
      await _stop('The decoder stopped.');
    }
  }

  Future<void> _refresh() async {
    if (_stopped || _polling) return;
    _polling = true;
    try {
      final rtc = _rtc;
      if (rtc != null) {
        rtc.refreshSize();
        final stats =
            (widget.onStatus == null && widget.onSample == null) ||
                !rtc.hasVideo
            ? null
            : await rtc.statistics();
        if (_stopped) return;
        final counters = [
          if (stats?.bytes case final int bytes) _rate(bytes),
          if (stats?.dropped case final int dropped) ' · $dropped dropped',
          if (stats?.concealed case final int total)
            ' · $total concealed samples',
        ].join();
        if (rtc.hasVideo) {
          widget.onSample?.call(
            PlaybackSample(
              elapsedMs: _elapsed.elapsedMilliseconds,
              webRtc: true,
              width: rtc.controls.width,
              height: rtc.controls.height,
              receivedBytes: stats?.bytes,
              decoder: stats?.decoder,
              decodedFrames: stats?.decoded,
              droppedVideoFrames: stats?.dropped,
              concealedSamples: stats?.concealed,
            ),
          );
        }
        widget.onStatus?.call(
          !rtc.hasVideo
              ? 'Connecting to WebRTC'
              : 'WebRTC · ${rtc.controls.width}×${rtc.controls.height}$counters · ${rtc.controls.hasInput ? "Control" : "View only"}',
        );
      } else {
        final stream = _session!;
        final count = await _decoder!.decodedFrames;
        if (_stopped) return;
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
          await _stop('The decoder did not produce video.');
          return;
        }
        final held =
            !widget.software &&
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
        final depth = widget.onStatus == null && widget.onSample == null
            ? null
            : await _decoder!.queueDepth;
        if (_stopped) return;
        final queues = depth == null
            ? ''
            : ' · queued V ${depth.video} A ${depth.audio}';
        if (count > 0) {
          widget.onSample?.call(
            PlaybackSample(
              elapsedMs: _elapsed.elapsedMilliseconds,
              webRtc: false,
              width: stream.width,
              height: stream.height,
              receivedBytes: stream.receivedBytes,
              decoder: _decoder!.decoder,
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
            ),
          );
        }
        widget.onStatus?.call(
          '${_decoder!.decoder} · ${stream.width}×${stream.height} · '
          '$count frames · ${stream.audioPackets} Opus$queues${_rate(stream.receivedBytes)} · '
          '${stream.droppedPackets} dropped · ${stream.hasInput ? "Control" : "View only"}',
        );
      }
      if (mounted && !_stopped) setState(() {});
    } on Object {
      await _stop('The decoder stopped.');
    } finally {
      _polling = false;
    }
  }

  Future<void> _stop([String? reason]) async {
    if (_stopped) return;
    _stopped = true;
    _stats?.cancel();
    _still.cancel();
    _attempt.cancel();
    _session?.close();
    if (mounted && reason != null) setState(() {});
    try {
      if (_rtc != null) {
        await _rtc!.close();
      } else {
        await _decoder?.close();
      }
    } finally {
      if (mounted && reason != null) widget.onDisconnected(reason);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_stop('Playback closed in the background.'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_stop());
    super.dispose();
  }

  // Navigator completes the push future before the outgoing route is
  // disposed. Release input, timers and playback at pop, before the owner
  // can detach the host lease during the reverse transition.
  void _onPop(bool didPop, Object? _) {
    if (!didPop || _stopped || !mounted) return;
    unawaited(_stop());
    setState(() {});
  }

  @override
  Widget build(BuildContext context) =>
      PopScope<Object?>(onPopInvokedWithResult: _onPop, child: _surface());

  Widget _surface() {
    final rtc = _rtc;
    final controls = _session?.controls ?? rtc?.controls;
    if (_stopped || controls == null || rtc != null && !rtc.initialized) {
      return const SizedBox.expand();
    }
    return Center(
      child: AspectRatio(
        aspectRatio: controls.width / controls.height,
        child: RemoteInput(
          session: controls,
          reserveSelect: widget.reserveSelect,
          child: rtc?.video ?? PacketVideo(player: _decoder!),
        ),
      ),
    );
  }
}
