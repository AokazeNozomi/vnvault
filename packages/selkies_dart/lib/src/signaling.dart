part of '../selkies_dart.dart';

/// WebRTC signaling for an upstream host already serving WebRTC.
/// The session token travels inside HELLO, never in the URL.
final class SelkiesSignaling {
  SelkiesSignaling._(this._socket);
  final WebSocket _socket;
  String? _peer;

  static Future<SelkiesSignaling> connect(
    Uri endpoint, {
    String token = '',
    String username = '',
    String password = '',
    SelkiesConnectionAttempt? attempt,
  }) async {
    if (token.isNotEmpty && (username.isNotEmpty || password.isNotEmpty)) {
      throw const FormatException('Use a token or a username and password');
    }
    if (endpoint.hasQuery || endpoint.hasFragment) {
      throw const FormatException('Expected a credential-free endpoint');
    }
    final url = endpoint.path.endsWith('/api/websockets')
        ? endpoint.resolve('webrtc/signaling/')
        : endpoint;
    if (!url.path.endsWith('/api/webrtc/signaling/')) {
      throw const FormatException('Expected the Selkies API endpoint');
    }
    final socket = await _upgrade(
      url,
      token: '',
      username: username,
      password: password,
      attempt: attempt,
    );
    attempt?._check(socket);
    socket.pingInterval = const Duration(seconds: 10);
    final hello = jsonEncode({
      'client_type': 'controller',
      'client_slot': 1,
      'client_strict_viewer': false,
      if (token.isNotEmpty) 'client_token': token,
      'display_id': 'primary',
      'display_position': 'right',
      'page_size': [1280, 800],
      'fullcolor_codecs': <String>[],
      'tenbit_codecs': <String>[],
    });
    socket.add('HELLO client $hello');
    return SelkiesSignaling._(socket);
  }

  /// One consumer. Handle offers in order before applying later ICE updates.
  Stream<Map<String, dynamic>> get messages async* {
    await for (final line in _socket) {
      if (line is! String || line.length > 1024 * 1024) {
        throw const FormatException('Unexpected signaling message');
      }
      if (line == 'HELLO') {
        _socket.add('SESSION server');
      } else if (line.startsWith('SESSION_OK ')) {
        _peer = line.substring('SESSION_OK '.length);
      } else if (line.startsWith('ERROR') || line.startsWith('KILL ')) {
        throw const WebSocketException('WebRTC session refused');
      } else if (_peer != null && line.startsWith('$_peer ')) {
        final message = jsonDecode(line.substring(_peer!.length + 1));
        if (message is! Map<String, dynamic>) {
          throw const FormatException('Invalid WebRTC message');
        }
        yield message;
      }
    }
  }

  void send(Map<String, dynamic> message) {
    if (_peer != null && _socket.readyState == WebSocket.open) {
      _socket.add('$_peer ${jsonEncode(message)}');
    }
  }

  void close() => unawaited(_socket.close().catchError((Object _) {}));
}
