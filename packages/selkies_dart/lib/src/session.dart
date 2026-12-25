part of '../selkies_dart.dart';

/// A one-shot handle for aborting a pending WebSocket or signaling upgrade.
/// After attachment, close the returned session to release control.
final class SelkiesConnectionAttempt {
  HttpClient? _pending;
  bool _started = false;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _pending?.close(force: true);
    _pending = null;
  }

  void _start(HttpClient client) {
    if (_cancelled) throw const WebSocketException('Connection cancelled');
    if (_started) throw StateError('Use a new connection attempt');
    _started = true;
    _pending = client;
  }

  // Cancellation can win the race after the HTTP connection has been
  // detached. Never send SETTINGS, audio commands or HELLO in that case.
  void _check(WebSocket socket) {
    if (!_cancelled) return;
    unawaited(socket.close().catchError((Object _) {}));
    throw const WebSocketException('Connection cancelled');
  }
}

/// A WebSocket upgrade must never forward credentials to a redirect target.
final class _UpgradeClient implements HttpClient {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Requested capture rate. The host can enforce a different limit.
enum SelkiesFrameRate {
  fps30(30),
  fps60(60);

  const SelkiesFrameRate(this.fps);
  final int fps;
}

/// The WebRTC peer negotiates its own codec and sets the resolution separately.
String selkiesVideoSettings({
  required bool webRtc,
  required SelkiesFrameRate frameRate,
}) {
  final settings = jsonEncode({
    'displayId': 'primary',
    if (!webRtc) ...{'initialClientWidth': 1280, 'initialClientHeight': 800},
    'framerate': frameRate.fps,
    if (!webRtc) ...{
      'encoder': 'h264enc',
      'video_fullcolor': false,
      'video_10bit': false,
      'audioRedundancy': false,
    },
  });
  return 'SETTINGS,$settings';
}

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
    _socket.listen(
      _receive,
      onError: (Object _) => _finish('Network error'),
      onDone: () => _finish('Host disconnected'),
    );
    _socket.add('_frag,1');
    _socket.add(selkiesVideoSettings(webRtc: false, frameRate: frameRate));
    _socket.add(_audio ? 'START_AUDIO' : 'STOP_AUDIO');
    _waitForKeyframe(startupTimeout);
    _tick = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _heartbeat(),
    );
  }

  static const defaultStartupTimeout = Duration(seconds: 30);

  /// Use a full /api/websockets URL and either Basic credentials or a token.
  /// [startupTimeout] bounds cold encoder startup after the upgrade.
  /// [keyframeTimeout] applies to recovery after a stream reset
  /// or rejected video frame. A healthy static picture has no idle deadline.
  static Future<SelkiesSession> connect(
    Uri endpoint, {
    required bool Function(MediaPacket packet) accept,
    String token = '',
    String username = '',
    String password = '',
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
    final socket = await _upgrade(
      endpoint,
      token: token,
      username: username,
      password: password,
      attempt: attempt,
    );
    attempt?._check(socket);
    return SelkiesSession._(
      socket,
      accept,
      audio,
      token.isNotEmpty,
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
  late final controls = SelkiesControls((line) {
    if (_socket.readyState == WebSocket.open) _socket.add(line);
  });
  late final Timer _tick;

  Timer? _keyframeDeadline;
  bool _explicitAccess = false;
  final _keyframes = KeyframeRequests();
  int _pressesAtRequest = 0;
  int? _frame;
  int _receivedAt = 0;
  int? _maxVideoGapMs;

  int _bytes = 0, _frames = 0, _opus = 0;
  int _rejectedVideoFrames = 0, _skippedDeltaFrames = 0, _audioDrops = 0;
  Future<String> get done => _ended.future;
  bool get hasInput => controls.hasInput;
  int get width => controls.width;
  int get height => controls.height;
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
    final held = _clock.elapsedMilliseconds - _receivedAt;
    _socket.add(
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
      _socket.add('REQUEST_KEYFRAME');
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

  void key(int keysym, {required bool down}) =>
      controls.key(keysym, down: down);
  void pointer(int x, int y, int buttons) => controls.pointer(x, y, buttons);
  void releaseInput() => controls.releaseInput();

  void _finish(String reason) {
    if (_ended.isCompleted) return;
    _tick.cancel();
    _keyframeDeadline?.cancel();
    _keyframeDeadline = null;
    controls.grant(false);
    _parser.reset();
    _ended.complete(reason);
    unawaited(_socket.close().catchError((Object _) {}));
  }

  void close() => _finish('Disconnected');
}

Future<WebSocket> _upgrade(
  Uri endpoint, {
  required String token,
  required String username,
  required String password,
  required SelkiesConnectionAttempt? attempt,
}) async {
  const local = {'127.0.0.1', '::1'};
  if (!(endpoint.scheme == 'wss' ||
          endpoint.scheme == 'ws' && local.contains(endpoint.host)) ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasQuery ||
      endpoint.hasFragment) {
    throw const FormatException(
      'Use a wss endpoint without embedded credentials or query parameters',
    );
  }
  if (username.contains(':') ||
      username.isEmpty != password.isEmpty ||
      token.isNotEmpty && username.isNotEmpty) {
    throw const FormatException('Use a token or a username and password');
  }
  final client = _UpgradeClient();
  try {
    attempt?._start(client.client);
    final socket = await WebSocket.connect(
      endpoint.toString(),
      customClient: client,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: 8 * 1024 * 1024,
      protocols: token.isEmpty
          ? null
          : [
              'selkies',
              'selkies.token.${base64Url.encode(utf8.encode(token)).replaceAll('=', '')}',
            ],
      headers: {
        if (username.isNotEmpty)
          HttpHeaders.authorizationHeader:
              'Basic ${base64.encode(utf8.encode('$username:$password'))}',
      },
    ).timeout(const Duration(seconds: 10));
    if (token.isNotEmpty && socket.protocol != 'selkies') {
      unawaited(socket.close());
      throw const WebSocketException('Secure protocol unavailable');
    }
    return socket;
  } finally {
    if (attempt != null && identical(attempt._pending, client.client)) {
      attempt._pending = null;
    }
    client.client.close(force: true);
  }
}
