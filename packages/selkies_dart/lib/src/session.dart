import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'connection.dart';
import 'controls.dart';
import 'keyframe_requests.dart';
import 'media_parser.dart';
import 'protocol.dart';

/// Open a fresh controller connection and decoder for each attachment.
final class SelkiesSession {
  SelkiesSession._(
    this._socket,
    this._accept,
    this._audio,
    this._secure,
    SelkiesFrameRate frameRate,
    Duration startupTimeout,
    this._keyframeTimeout,
  ) {
    // A cold host can block its event loop while starting the encoder.
    // The initial frame deadline already bounds an unresponsive host.
    _socket.pingInterval = const Duration(seconds: 15);
    _subscription = _socket.listen(
      _receive,
      onError: (Object _) => _finish('Network error'),
      onDone: () => _finish('Host disconnected'),
    );
    _send('_frag,1');
    _send(selkiesVideoSettings(webRtc: false, frameRate: frameRate));
    _send(_audio ? 'START_AUDIO' : 'STOP_AUDIO');
    if (!_ended.isCompleted) {
      _waitForKeyframe(startupTimeout);
      _tick = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _heartbeat(),
      );
    }
  }

  static const defaultStartupTimeout = Duration(seconds: 30);

  /// Use a full /api/websockets URL and a [SelkiesAuth] credential.
  /// [startupTimeout] bounds cold encoder startup after the upgrade.
  /// [keyframeTimeout] applies to recovery after a stream reset
  /// or rejected video frame. A healthy static picture has no idle deadline.
  static Future<SelkiesSession> connect(
    Uri endpoint, {
    required bool Function(MediaPacket packet) accept,
    SelkiesAuth auth = const SelkiesAnonymousAuth(),
    bool audio = true,
    SelkiesFrameRate frameRate = SelkiesFrameRate.fps30,
    Duration startupTimeout = defaultStartupTimeout,
    Duration keyframeTimeout = const Duration(seconds: 15),
    SelkiesConnectionAttempt? attempt,
  }) async {
    if (startupTimeout <= Duration.zero) {
      throw ArgumentError.value(startupTimeout, 'startupTimeout');
    }
    if (keyframeTimeout <= Duration.zero) {
      throw ArgumentError.value(keyframeTimeout, 'keyframeTimeout');
    }
    final socket = await upgradeSelkiesSocket(
      endpoint,
      auth: auth,
      attempt: attempt,
    );
    return SelkiesSession._(
      socket,
      accept,
      audio,
      auth is SelkiesTokenAuth,
      frameRate,
      startupTimeout,
      keyframeTimeout,
    );
  }

  final WebSocket _socket;
  final bool Function(MediaPacket) _accept;
  final bool _audio;
  final bool _secure;
  final Duration _keyframeTimeout;
  final _parser = SelkiesMediaParser();
  final _ended = Completer<String>();
  final _clock = Stopwatch()..start();
  late final SelkiesControls controls = SelkiesControls(_send);
  StreamSubscription<dynamic>? _subscription;
  Timer? _tick;

  Timer? _keyframeDeadline;
  bool _explicitAccess = false;
  bool _finishing = false;
  final _keyframes = KeyframeRequests();
  int _pressesAtRequest = 0;
  int? _frame;
  int _receivedAt = 0;
  int? _maxVideoGapMs;

  int _bytes = 0, _frames = 0, _opus = 0;
  int _rejectedVideoFrames = 0, _skippedDeltaFrames = 0, _audioDrops = 0;
  Future<String> get done => _ended.future;
  int get receivedBytes => _bytes;
  int get acceptedFrames => _frames;
  int get audioPackets => _opus;
  int get droppedPackets => droppedVideoFrames + _audioDrops;
  int get droppedVideoFrames => _rejectedVideoFrames + _skippedDeltaFrames;

  /// Frames offered to the consumer that it declined to enqueue.
  int get rejectedVideoFrames => _rejectedVideoFrames;

  /// Dependent frames withheld until the next keyframe.
  int get skippedDeltaFrames => _skippedDeltaFrames;

  /// Longest completed interval between whole H.264 frames on this attachment.
  /// Includes discarded frames and still scenes. Excludes pipeline restarts.
  int? get maxVideoGapMs => _maxVideoGapMs;

  /// Time since the last whole H.264 frame, independent of audio and control.
  int? get videoIdleMs => _frame == null || _ended.isCompleted
      ? null
      : _clock.elapsedMilliseconds - _receivedAt;

  int get droppedAudioPackets => _audioDrops;
  int get keyframeRequests => _keyframes.count;
  bool get waitingForKeyframe => _keyframeDeadline != null;

  bool _send(String line) {
    if (_ended.isCompleted || _socket.readyState != WebSocket.open) {
      return false;
    }
    try {
      _socket.add(line);
      return true;
    } on Object {
      _finish('Network error');
      return false;
    }
  }

  void _waitForKeyframe([Duration? timeout]) {
    // Repeated rejected deltas must never extend the recovery deadline.
    _keyframeDeadline ??= Timer(timeout ?? _keyframeTimeout, () {
      _finish('Timed out waiting for H.264 video');
    });
  }

  void _receive(dynamic data) {
    if (_ended.isCompleted) return;
    try {
      if (data is String) {
        if (data == 'MODE websockets' && !_secure && !_explicitAccess) {
          // Legacy controller connections do not receive MK_ACCESS.
          controls.grant(true);
        } else if (data.startsWith('MK_ACCESS,')) {
          _explicitAccess = true;
          controls.grant(data == 'MK_ACCESS,1');
        } else if (data.startsWith('KILL ') || data == 'MODE webrtc') {
          _finish('Host ended WebSocket playback');
        } else if (data.startsWith('PIPELINE_RESETTING ')) {
          _parser.reset();
          _frame = null;
          _waitForKeyframe();
          requestKeyframe();
        }
        return;
      }
      final bytes = data as Uint8List;
      _bytes += bytes.length;
      final packet = _parser.add(bytes);
      if (packet is H264Frame) {
        final now = _clock.elapsedMilliseconds;
        final gap = now - _receivedAt;
        if (_frame != null && gap > (_maxVideoGapMs ?? -1)) {
          _maxVideoGapMs = gap;
        }
        _frame = packet.id;
        _receivedAt = now;
        _ack();
        final skip = waitingForKeyframe && !packet.keyFrame;
        if (skip || !_accept(packet)) {
          if (skip) {
            _skippedDeltaFrames++;
          } else {
            _rejectedVideoFrames++;
          }
          _waitForKeyframe();
          _requestKeyframe(recovery: _frames > 0);
          return;
        }
        _keyframes.accepted();
        _keyframeDeadline?.cancel();
        _keyframeDeadline = null;
        controls.width = packet.width;
        controls.height = packet.height;
        if (_frames == 0) _socket.pingInterval = const Duration(seconds: 10);
        _frames++;
      } else if (packet is OpusPacket && _audio) {
        if (_accept(packet)) {
          _opus++;
        } else {
          _audioDrops++;
        }
      }
    } on FormatException {
      _finish('Invalid media or unsupported codec');
    } on Object {
      _finish('Playback failed');
    }
  }

  void _ack() {
    if (_ended.isCompleted || _socket.readyState != WebSocket.open) return;
    final held = _clock.elapsedMilliseconds - _receivedAt;
    _send(
      'CLIENT_FRAME_ACK $_frame $held ${DateTime.now().millisecondsSinceEpoch} $_bytes',
    );
  }

  /// Ask for a fresh frame. Returns the remaining cooldown if rate limited.
  /// Set [afterPress] only for a buffered picture after a new input press.
  Duration? requestKeyframe({bool afterPress = false}) {
    final recovery =
        afterPress &&
        _frames > 0 &&
        !waitingForKeyframe &&
        controls.presses != _pressesAtRequest;
    final delay = _requestKeyframe(recovery: recovery);
    return delay > 0 ? Duration(milliseconds: delay) : null;
  }

  int _requestKeyframe({required bool recovery}) {
    if (_ended.isCompleted || _socket.readyState != WebSocket.open) return 0;
    final delay = _keyframes.takeOrDelay(
      _clock.elapsedMilliseconds,
      recovery: recovery,
    );
    if (delay == 0) {
      _pressesAtRequest = controls.presses;
      _send('REQUEST_KEYFRAME');
    }
    return delay;
  }

  void _heartbeat() {
    if (_ended.isCompleted) return;
    if (_frame != null && _clock.elapsedMilliseconds - _receivedAt >= 250) {
      _ack();
    }
    if (waitingForKeyframe && _clock.elapsedMilliseconds >= 1000) {
      requestKeyframe();
    }
    controls.heartbeat();
  }

  void _finish(String reason) {
    if (_finishing || _ended.isCompleted) return;
    _finishing = true;
    _tick?.cancel();
    _keyframeDeadline?.cancel();
    _keyframeDeadline = null;
    controls.grant(false);
    _parser.reset();
    _ended.complete(reason);
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    unawaited(_socket.close().catchError((Object _) {}));
  }

  void close() => _finish('Disconnected');
}
