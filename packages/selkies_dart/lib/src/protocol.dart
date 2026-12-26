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
}

/// Authenticate using HTTP Basic credentials.
final class SelkiesBasicAuth extends SelkiesAuth {
  const SelkiesBasicAuth({required this.username, required this.password});
  final String username;
  final String password;
}

/// Connect without credentials (for isolated local fixtures only).
final class SelkiesAnonymousAuth extends SelkiesAuth {
  const SelkiesAnonymousAuth();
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
