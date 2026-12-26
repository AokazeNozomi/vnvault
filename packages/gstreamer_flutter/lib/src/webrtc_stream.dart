import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'linux_audio_probe.dart';
import 'playback_sample.dart';
import 'stream_transport.dart';

/// The desktop plugin registers a native stream in onAddStream, which can
/// follow onTrack. Looking up the stream before registration silently fails.
final class DesktopVideoBinding {
  DesktopVideoBinding(this._renderer, this._onFailure);

  final RTCVideoRenderer _renderer;
  final VoidCallback _onFailure;
  MediaStream? _video;
  bool _registered = false;
  bool _closed = false;
  Future<void> _pending = Future.value();

  void track(MediaStream stream) {
    if (_closed) return;
    _video = stream;
    _registered = false;
    _attach(stream);
  }

  void registered(MediaStream stream) {
    final video = _video;
    if (video == null ||
        _registered ||
        video.id != stream.id ||
        video.ownerTag != stream.ownerTag) {
      return;
    }
    _registered = true;
    _attach(video, retry: true);
  }

  void _attach(MediaStream stream, {bool retry = false}) {
    _pending = _pending.then((_) async {
      if (!identical(_video, stream)) return;
      if (retry && _renderer.videoWidth > 0 && _renderer.videoHeight > 0) {
        return;
      }
      try {
        // The desktop plugin selects the stream's first video track for ''.
        await _renderer.setSrcObject(stream: stream, trackId: '');
      } on Object {
        if (identical(_video, stream)) _onFailure();
      }
    });
  }

  Future<void> close() {
    _closed = true;
    _video = null;
    return _pending;
  }
}

/// A receive-only peer. It never requests camera or microphone access.
final class RtcStream implements StreamTransport {
  RtcStream({
    required this.frameRate,
    @visibleForTesting RTCVideoRenderer? renderer,
    @visibleForTesting
    Future<RTCPeerConnection> Function(Map<String, dynamic> configuration)?
    createPeer,
    @visibleForTesting this._checkAudio,
  }) : _renderer = renderer ?? RTCVideoRenderer(),
       _createPeer = createPeer ?? createPeerConnection;

  final SelkiesFrameRate frameRate;
  final RTCVideoRenderer _renderer;
  final Future<RTCPeerConnection> Function(Map<String, dynamic>) _createPeer;
  final Future<bool> Function()? _checkAudio;
  final LinuxAudioProbe _audioProbe = LinuxAudioProbe();

  DesktopVideoBinding? _desktop;
  final _ended = Completer<String>();
  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  SelkiesSignaling? _signal;
  Future<void>? _negotiation;
  Timer? _heartbeat;
  Timer? _deadline;
  bool _closed = false;
  bool _secure = false;
  bool initialized = false;
  bool get hasVideo => _renderer.videoWidth > 0 && _renderer.videoHeight > 0;

  @override
  bool get isReady => initialized;

  Future<
    ({int? bytes, int? dropped, int? concealed, int? decoded, String? decoder})?
  >
  statistics() async {
    final peer = _peer;
    if (peer == null || _closed) return null;
    try {
      int? bytes, dropped, concealed, decoded;
      String? decoder;
      for (final report in await peer.getStats()) {
        if (report.type != 'inbound-rtp') continue;
        int? count(String key) {
          final value = report.values[key];
          if (value is num && value.isFinite) return value.toInt();
          return int.tryParse('$value');
        }

        if (count('bytesReceived') case final int value) {
          bytes = (bytes ?? 0) + value;
        }
        if (count('framesDecoded') case final int value) {
          decoded = (decoded ?? 0) + value;
          if (report.values['decoderImplementation'] case final String name) {
            decoder = name;
          }
        }
        if (count('framesDropped') case final int value) {
          dropped = (dropped ?? 0) + value;
        }
        if (count('concealedSamples') case final int value) {
          concealed = (concealed ?? 0) + value;
        }
      }
      return (
        bytes: bytes,
        dropped: dropped,
        concealed: concealed,
        decoded: decoded,
        decoder: decoder,
      );
    } on Object {
      // Some native peers omit counters. Playback does not depend on them.
      return null;
    }
  }

  @override
  late final controls = SelkiesControls(_send);

  @override
  Widget get video => RTCVideoView(_renderer);

  @override
  Future<String> get done => _ended.future;

  @override
  Future<void> open(
    Uri endpoint, {
    required SelkiesConnectionAttempt attempt,
    required SelkiesAuth auth,
    required bool audio,
  }) async {
    _secure = auth is SelkiesTokenAuth;
    if (Platform.isLinux &&
        !await (_checkAudio?.call() ?? _audioProbe.available())) {
      _finish(
        'WebRTC requires pactl and a working PulseAudio or PipeWire Pulse service, even when muted.',
      );
      return;
    }
    if (_closed) return;
    await _renderer.initialize();
    if (_closed) {
      await _renderer.dispose();
      return;
    }
    initialized = true;
    final peer = await _createPeer({
      'sdpSemantics': 'unified-plan',
      'iceServers': <Map<String, dynamic>>[],
    });
    if (_closed) {
      await peer.dispose();
      return;
    }
    _peer = peer;
    peer.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _finish('WebRTC transport failed.');
      }
    };
    peer.onIceCandidate = (candidate) {
      if (!_closed && candidate.candidate?.isNotEmpty == true) {
        _signal?.send({'ice': candidate.toMap()});
      }
    };
    if (Platform.isWindows || Platform.isLinux) {
      final binding = DesktopVideoBinding(
        _renderer,
        () => _finish('WebRTC video attachment failed.'),
      );
      _desktop = binding;
      peer.onAddStream = binding.registered;
    }
    peer.onTrack = (event) {
      if (_closed || _ended.isCompleted) return;
      if (event.track.kind == 'audio') event.track.enabled = audio;
      if (event.track.kind == 'video' && event.streams.isNotEmpty) {
        final stream = event.streams.first;
        final desktop = _desktop;
        if (desktop == null) {
          _renderer.srcObject = stream;
        } else {
          desktop.track(stream);
        }
      }
    };
    peer.onDataChannel = _onChannel;
    final signal = await SelkiesSignaling.connect(
      endpoint,
      attempt: attempt,
      auth: auth,
    );
    if (_closed || _ended.isCompleted) {
      signal.close();
      return;
    }
    _signal = signal;
    _deadline = Timer(
      SelkiesSession.defaultStartupTimeout,
      () => _finish('Timed out waiting for WebRTC video.'),
    );
    _heartbeat = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => controls.heartbeat(),
    );
    _negotiation = _negotiate(signal, peer);
  }

  Future<void> _negotiate(
    SelkiesSignaling signal,
    RTCPeerConnection peer,
  ) async {
    try {
      final candidates = <RTCIceCandidate>[];
      var offered = false;
      await for (final message in signal.messages) {
        if (_closed) return;
        final sdp = message['sdp'];
        final ice = message['ice'];
        if (sdp is Map<String, dynamic> && sdp['type'] == 'offer') {
          await peer.setRemoteDescription(
            RTCSessionDescription(sdp['sdp'] as String, 'offer'),
          );
          if (_closed) return;
          final answer = await peer.createAnswer();
          if (_closed) return;
          await peer.setLocalDescription(answer);
          if (_closed) return;
          signal.send({'sdp': answer.toMap()});
          offered = true;
          for (final candidate in candidates) {
            if (_closed) return;
            await peer.addCandidate(candidate);
          }
          candidates.clear();
        } else if (ice is Map<String, dynamic>) {
          final candidate = RTCIceCandidate(
            ice['candidate'] as String?,
            ice['sdpMid'] as String?,
            ice['sdpMLineIndex'] as int?,
          );
          if (offered) {
            await peer.addCandidate(candidate);
          } else if (candidates.length < 128) {
            candidates.add(candidate);
          }
        }
      }
      if (_closed) return;
      _finish('WebRTC signaling disconnected.');
    } on Object {
      if (_closed) return;
      _finish('WebRTC negotiation failed.');
    }
  }

  void _onChannel(RTCDataChannel channel) {
    // Selkies also opens an unordered channel for optional pointer updates.
    // All button releases and keyboard changes need the reliable channel.
    if (_ended.isCompleted || channel.label == 'pointer') return;
    _channel = channel;
    var opened = false;
    void onState(RTCDataChannelState state) {
      if (_ended.isCompleted || channel != _channel) return;
      if (state == RTCDataChannelState.RTCDataChannelOpen && !opened) {
        opened = true;
        if (!_secure) controls.grant(true);
        _send(selkiesVideoSettings(webRtc: true, frameRate: frameRate));
        _send('r,1280x800');
        _send('START_VIDEO');
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        _finish('WebRTC input channel closed.');
      }
    }

    channel.onMessage = (message) {
      if (_ended.isCompleted ||
          channel != _channel ||
          message.isBinary ||
          message.text.length > 1024 * 1024) {
        return;
      }
      try {
        final decoded = jsonDecode(message.text);
        if (decoded is! Map<String, dynamic>) return;
        if (decoded['type'] == 'ping') {
          _send('pong,${DateTime.now().millisecondsSinceEpoch / 1000}');
        }
        final data = decoded['data'];
        if (decoded['type'] == 'system' && data is Map<String, dynamic>) {
          final action = data['action'];
          if (action is String && action.startsWith('mk_access,')) {
            controls.grant(action == 'mk_access,1');
          }
        }
      } on FormatException {
        // Ignore non-JSON notifications.
      }
    };
    channel.onDataChannelState = onState;
    if (channel.state != null) onState(channel.state!);
  }

  void refreshSize() {
    if (hasVideo) {
      _deadline?.cancel();
      controls.width = _renderer.videoWidth;
      controls.height = _renderer.videoHeight;
    }
  }

  @override
  Future<({String? status, PlaybackSample? sample})> poll({
    required int elapsedMs,
    required bool includeDiagnostics,
    required String Function(int bytes) formatRate,
  }) async {
    if (_closed) return (status: null, sample: null);
    refreshSize();
    final stats = includeDiagnostics && hasVideo ? await statistics() : null;
    if (_closed) return (status: null, sample: null);
    final counters = [
      if (stats?.bytes case final int bytes) formatRate(bytes),
      if (stats?.dropped case final int dropped) ' · $dropped dropped',
      if (stats?.concealed case final int total) ' · $total concealed samples',
    ].join();
    final sample = hasVideo
        ? WebRtcPlaybackSample(
            elapsedMs: elapsedMs,
            width: controls.width,
            height: controls.height,
            receivedBytes: stats?.bytes,
            decoder: stats?.decoder,
            decodedFrames: stats?.decoded,
            droppedVideoFrames: stats?.dropped,
            concealedSamples: stats?.concealed,
          )
        : null;
    final status = !hasVideo
        ? 'Connecting to WebRTC'
        : 'WebRTC · ${controls.width}×${controls.height}$counters · ${controls.hasInput ? "Control" : "View only"}';
    return (status: status, sample: sample);
  }

  void _send(String line) {
    final channel = _channel;
    if (channel == null ||
        channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      return;
    }
    unawaited(
      channel.send(RTCDataChannelMessage(line)).catchError((Object _) {
        _finish('WebRTC control send failed.');
      }),
    );
  }

  void _finish(String reason) {
    if (_ended.isCompleted) return;
    _deadline?.cancel();
    _heartbeat?.cancel();
    unawaited(_desktop?.close());
    controls.grant(false);
    _ended.complete(reason);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _audioProbe.cancel();
    _finish('Disconnected');
    _signal?.close();
    try {
      await _negotiation?.catchError((Object _) {});
      // Cancel queued attachments and drain a native bind already in flight
      // before either the peer or the renderer releases its resources.
      await _desktop?.close();
      // flutter_webrtc drains every data channel (including the optional
      // pointer channel) before it releases its native peer.
      await _peer?.dispose();
    } finally {
      if (initialized) await _renderer.dispose();
    }
  }
}
