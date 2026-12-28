import 'package:vnvault_client/validation.dart' show validateSecureOrigin;

import 'origins_io.dart' if (dart.library.js_interop) 'origins_stub.dart' as platform;

/// Parses and validates an HTTPS or loopback HTTP library server origin,
/// normalizing the path with a trailing slash.
Uri parseServerOrigin(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null) {
    throw const FormatException('Use HTTPS or a loopback address.');
  }
  final safe = validateSecureOrigin(uri);
  return safe.path.endsWith('/') ? safe : safe.replace(path: '${safe.path}/');
}

/// Returns true when [uri] is a valid secure or loopback server origin.
bool isSafeServerOrigin(Uri uri) {
  try {
    validateSecureOrigin(uri);
    return true;
  } on FormatException {
    return false;
  }
}

/// Parses and validates a Selkies WebSocket streaming endpoint.
Uri parseStreamEndpoint(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null) {
    throw const FormatException(
      'Use a wss endpoint without embedded credentials or query parameters',
    );
  }
  return platform.validateStreamEndpointUri(uri);
}
