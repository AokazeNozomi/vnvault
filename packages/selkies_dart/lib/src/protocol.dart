import 'dart:convert';

/// Requested capture rate. The host can enforce a different limit.
enum SelkiesFrameRate {
  fps30(30),
  fps60(60);

  const SelkiesFrameRate(this.fps);
  final int fps;
}

/// Authentication mode for a Selkies WebSocket or signaling connection.
sealed class SelkiesAuth {
  const SelkiesAuth();
}

/// Authenticate using a short-lived Selkies session token.
final class SelkiesTokenAuth extends SelkiesAuth {
  const SelkiesTokenAuth(this.token);
  final String token;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SelkiesTokenAuth && other.token == token;

  @override
  int get hashCode => Object.hash(SelkiesTokenAuth, token);
}

/// Authenticate using HTTP Basic credentials.
final class SelkiesBasicAuth extends SelkiesAuth {
  const SelkiesBasicAuth({required this.username, required this.password});
  final String username;
  final String password;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SelkiesBasicAuth &&
          other.username == username &&
          other.password == password;

  @override
  int get hashCode => Object.hash(SelkiesBasicAuth, username, password);
}

/// Connect without credentials (for isolated local fixtures only).
final class SelkiesAnonymousAuth extends SelkiesAuth {
  const SelkiesAnonymousAuth();

  @override
  bool operator ==(Object other) => other is SelkiesAnonymousAuth;

  @override
  int get hashCode => (SelkiesAnonymousAuth).hashCode;
}

/// Validates a Selkies WebSocket endpoint.
///
/// Accepts only `wss` or numeric loopback `ws` (`127.0.0.1` or `::1`) URLs
/// with a non-empty host and no userInfo, query parameters or fragment.
Uri validateSelkiesEndpoint(Uri uri) {
  const local = {'127.0.0.1', '::1'};
  if (!(uri.scheme == 'wss' ||
          uri.scheme == 'ws' && local.contains(uri.host)) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(
      'Use a wss endpoint without embedded credentials or query parameters',
    );
  }
  return uri;
}

/// Validates [auth] before initiating a network upgrade.
void validateSelkiesAuth(SelkiesAuth auth) {
  switch (auth) {
    case SelkiesAnonymousAuth():
      return;
    case SelkiesTokenAuth(:final token):
      if (token.isEmpty) {
        throw const FormatException('Token must not be empty');
      }
    case SelkiesBasicAuth(:final username, :final password):
      if (username.isEmpty || password.isEmpty || username.contains(':')) {
        throw const FormatException('Use a valid username and password');
      }
  }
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

/// Unordered optional pointer channel opened alongside the reliable channel.
const selkiesPointerChannelLabel = 'pointer';

/// Startup control commands sent when the WebRTC data channel opens.
List<String> selkiesWebRtcStartupCommands({
  required SelkiesFrameRate frameRate,
  int width = 1280,
  int height = 800,
}) => [
  selkiesVideoSettings(webRtc: true, frameRate: frameRate),
  'r,${width}x$height',
  'START_VIDEO',
];

/// Reply sent for an inbound WebRTC data-channel `ping` message.
String selkiesPong([DateTime? timestamp]) =>
    'pong,${(timestamp ?? DateTime.now()).millisecondsSinceEpoch / 1000}';

/// Parsed inbound notification from a Selkies WebRTC data channel.
sealed class SelkiesDataChannelEvent {
  const SelkiesDataChannelEvent();
}

/// Host keepalive ping expecting a [selkiesPong] reply.
final class SelkiesPingEvent extends SelkiesDataChannelEvent {
  const SelkiesPingEvent();
}

/// Host input ownership update (`mk_access,1` or `mk_access,0`).
final class SelkiesInputAccessEvent extends SelkiesDataChannelEvent {
  const SelkiesInputAccessEvent(this.allowed);
  final bool allowed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SelkiesInputAccessEvent && other.allowed == allowed;

  @override
  int get hashCode => Object.hash(SelkiesInputAccessEvent, allowed);
}

/// Parses a text message from a Selkies WebRTC data channel.
///
/// Returns `null` for non-JSON, oversized, or unrecognized notifications.
SelkiesDataChannelEvent? parseSelkiesDataChannelMessage(String text) {
  if (text.length > 1024 * 1024) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) return null;
    final type = decoded['type'];
    if (type == 'ping') return const SelkiesPingEvent();
    final data = decoded['data'];
    if (type == 'system' && data is Map<String, dynamic>) {
      final action = data['action'];
      if (action is String && action.startsWith('mk_access,')) {
        return SelkiesInputAccessEvent(action == 'mk_access,1');
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}
