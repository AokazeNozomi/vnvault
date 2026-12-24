part of '../selkies_dart.dart';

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

/// Open a fresh controller connection and decoder for each attachment.
final class SelkiesSession {
  SelkiesSession._(this._socket, this._accept, this._audio, this._secure) {
    _socket.pingInterval = const Duration(seconds: 10);
    _socket.listen(
      _receive,
      onError: (Object _) => _finish('Network error'),
      onDone: () => _finish('Host disconnected'),
    );
    _socket.add('_frag,1');
    final settings = jsonEncode({
      'displayId': 'primary',
      'initialClientWidth': 1280,
      'initialClientHeight': 800,
      'framerate': 30,
      'encoder': 'h264enc',
      'video_fullcolor': false,
      'video_10bit': false,
      'audioRedundancy': false,
    });
    _socket.add('SETTINGS,$settings');
    _socket.add(_audio ? 'START_AUDIO' : 'STOP_AUDIO');
    _tick = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _heartbeat(),
    );
  }

  /// Use a full /api/websockets URL and either Basic credentials or a token.
  static Future<SelkiesSession> connect(
    Uri endpoint, {
    required bool Function(MediaPacket packet) accept,
    String token = '',
    String username = '',
    String password = '',
    bool audio = true,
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
      return SelkiesSession._(socket, accept, audio, token.isNotEmpty);
    } finally {
      client.client.close(force: true);
    }
  }

  final WebSocket _socket;
  final bool Function(MediaPacket) _accept;
  final bool _audio;
  final bool _secure;
  final _parser = SelkiesMediaParser();
  final _ended = Completer<String>();
  final _clock = Stopwatch()..start();
  final _keys = <int>{};
  late final Timer _tick;
  bool _hasInput = false;
  bool _needKey = true;
  int _lastRequest = -1000;
  int? _frame;
  int _receivedAt = 0;
  int _x = 0, _y = 0, _mask = 0;
  int _width = 1280, _height = 800;
  int _bytes = 0, _frames = 0, _opus = 0, _drops = 0;
  Future<String> get done => _ended.future;
  bool get hasInput => _hasInput && !_ended.isCompleted;
  int get width => _width;
  int get height => _height;
  int get receivedBytes => _bytes;
  int get acceptedFrames => _frames;
  int get audioPackets => _opus;
  int get droppedPackets => _drops;

  void _receive(dynamic data) {
    if (_ended.isCompleted) return;
    try {
      if (data is String) {
        if (data == 'MODE websockets' && !_secure) {
          // Legacy controller connections do not receive MK_ACCESS.
          _hasInput = true;
        } else if (data.startsWith('MK_ACCESS,')) {
          _hasInput = data == 'MK_ACCESS,1';
          if (!_hasInput) releaseInput();
        } else if (data.startsWith('KILL ') || data == 'MODE webrtc') {
          _finish('Host ended WebSocket playback');
        } else if (data.startsWith('PIPELINE_RESETTING ')) {
          _parser.reset();
          _frame = null;
          _needKey = true;
        }
        return;
      }
      final bytes = data as Uint8List;
      _bytes += bytes.length;
      final packet = _parser.add(bytes);
      if (packet is H264Frame) {
        _frame = packet.id;
        _receivedAt = _clock.elapsedMilliseconds;
        _ack();
        if ((_needKey && !packet.keyFrame) || !_accept(packet)) {
          _drops++;
          _needKey = true;
          _requestKey();
          return;
        }
        _needKey = false;
        _width = packet.width;
        _height = packet.height;
        _frames++;
      } else if (packet is OpusPacket && _audio) {
        if (_accept(packet)) {
          _opus++;
        } else {
          _drops++;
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

  void _requestKey() {
    if (_clock.elapsedMilliseconds - _lastRequest < 1000) return;
    _lastRequest = _clock.elapsedMilliseconds;
    _socket.add('REQUEST_KEYFRAME');
  }

  void _heartbeat() {
    if (_ended.isCompleted) return;
    if (_frames == 0 && _clock.elapsed.inSeconds >= 15) {
      _finish('Timed out waiting for H.264 video');
      return;
    }
    if (_frame != null && _clock.elapsedMilliseconds - _receivedAt >= 250) {
      _ack();
    }
    if (_needKey && _clock.elapsedMilliseconds >= 1000) _requestKey();
    if (hasInput && _keys.isNotEmpty) _socket.add('kh,${_keys.join(',')}');
  }

  /// X11 keysyms, including printable Latin-1 code points.
  void key(int keysym, {required bool down}) {
    if (!hasInput || keysym <= 0 || keysym > 0x1fffffff) return;
    if (down ? _keys.add(keysym) : _keys.remove(keysym)) {
      _socket.add('${down ? "kd" : "ku"},$keysym');
    }
  }

  /// Coordinates in video pixels. Buttons use X11 left/middle/right bits.
  void pointer(int x, int y, int buttons) {
    if (!hasInput) return;
    _x = x.clamp(0, _width - 1);
    _y = y.clamp(0, _height - 1);
    _mask = buttons & 7;
    _socket.add('m,$_x,$_y,$_mask,0');
  }

  void releaseInput() {
    if (hasInput && _socket.readyState == WebSocket.open) {
      if (_mask != 0) pointer(_x, _y, 0);
      if (_keys.isNotEmpty) _socket.add('kr');
    }
    _mask = 0;
    _keys.clear();
  }

  void _finish(String reason) {
    if (_ended.isCompleted) return;
    _tick.cancel();
    releaseInput();
    _parser.reset();
    _ended.complete(reason);
    unawaited(_socket.close().catchError((Object _) {}));
  }

  void close() => _finish('Disconnected');
}
