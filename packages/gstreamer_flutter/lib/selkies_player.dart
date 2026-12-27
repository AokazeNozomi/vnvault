import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'src/playback_sample.dart';
import 'src/remote_input.dart';
import 'src/stream_transport.dart';
import 'src/webrtc_stream.dart';
import 'src/websocket_stream.dart';

export 'package:selkies_dart/selkies_dart.dart'
    show
        SelkiesAnonymousAuth,
        SelkiesAuth,
        SelkiesBasicAuth,
        SelkiesFrameRate,
        SelkiesTokenAuth;

export 'src/playback_sample.dart'
    show PlaybackSample, WebRtcPlaybackSample, WebSocketPlaybackSample;
export 'src/remote_input.dart' show RemoteInput;

/// Mount inside a bounded area. Use a new key when switching session or transport.
/// WebRTC requires a host already serving that transport. No automatic switching.
class SelkiesPlayer extends StatefulWidget {
  const SelkiesPlayer({
    super.key,
    required this.endpoint,
    required this.onDisconnected,
    this.auth = const SelkiesAnonymousAuth(),
    this.webRtc = false,
    this.software = false,
    this.audio = true,
    this.reserveSelect = false,
    this.frameRate = SelkiesFrameRate.fps30,
    this.onStatus,
    this.onSample,
  });
  final Uri endpoint;
  final SelkiesAuth auth;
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
  late final StreamTransport _transport;
  Timer? _stats;
  bool _stopped = false;
  bool _polling = false;
  (int, int)? _videoSize;
  int _bytes = 0;
  final _interval = Stopwatch()..start();
  final _elapsed = Stopwatch()..start();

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
    _transport = widget.webRtc
        ? RtcStream(frameRate: widget.frameRate)
        : WebSocketStream(
            frameRate: widget.frameRate,
            software: widget.software,
          );
    WidgetsBinding.instance.addObserver(this);
    unawaited(_connect());
  }

  @override
  void didUpdateWidget(SelkiesPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      widget.endpoint == oldWidget.endpoint &&
          widget.auth == oldWidget.auth &&
          widget.webRtc == oldWidget.webRtc &&
          widget.software == oldWidget.software &&
          widget.audio == oldWidget.audio &&
          widget.frameRate == oldWidget.frameRate,
      'Give SelkiesPlayer a new Key when changing session, credentials, or transport.',
    );
  }

  Future<void> _connect() async {
    try {
      await _transport.open(
        widget.endpoint,
        attempt: _attempt,
        auth: widget.auth,
        audio: widget.audio,
      );
      if (_stopped) return;
      if (_transport.isReady) {
        _videoSize = (_transport.controls.width, _transport.controls.height);
      }
      if (mounted) setState(() {});
      _stats = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _refresh(),
      );
      await _stop(await _transport.done);
    } on Object {
      await _stop(
        'Could not start playback. Check the endpoint, credentials and decoder.',
      );
    }
  }

  Future<void> _refresh() async {
    if (_stopped || _polling) return;
    _polling = true;
    final ({String? status, PlaybackSample? sample}) update;
    try {
      update = await _transport.poll(
        elapsedMs: _elapsed.elapsedMilliseconds,
        includeDiagnostics: widget.onStatus != null || widget.onSample != null,
        formatRate: _rate,
      );
    } on Object {
      _polling = false;
      await _stop('The decoder stopped.');
      return;
    }
    try {
      if (_stopped) return;
      if (update.sample case final sample?) widget.onSample?.call(sample);
      if (update.status case final status?) widget.onStatus?.call(status);
      if (mounted && !_stopped && _transport.isReady) {
        final size = (_transport.controls.width, _transport.controls.height);
        if (size != _videoSize) {
          _videoSize = size;
          setState(() {});
        }
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _stop([String? reason]) async {
    if (_stopped) return;
    _stopped = true;
    _stats?.cancel();
    _attempt.cancel();
    if (mounted && reason != null) setState(() {});
    try {
      await _transport.close();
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
    if (_stopped || !_transport.isReady) {
      return const SizedBox.expand();
    }
    final controls = _transport.controls;
    return Center(
      child: AspectRatio(
        aspectRatio: controls.width / controls.height,
        child: RemoteInput(
          controls: controls,
          reserveSelect: widget.reserveSelect,
          child: _transport.video,
        ),
      ),
    );
  }
}
