import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'external_links_io.dart'
    if (dart.library.js_interop) 'external_links_web.dart'
    as platform;

final _controlOrSpace = RegExp(r'[\x00-\x20\x7f]');

/// Provider wrapping [openExternalUrl] so tests can inspect validated HTTPS opens.
final externalUrlLauncherProvider =
    Provider<Future<bool> Function(String raw)>((_) => openExternalUrl);

/// Validates that [raw] is a safe HTTPS URL suitable for opening externally.
///
/// Allows only `https` with a non-empty host, no embedded credentials, no
/// control characters or raw whitespace, no backslashes, and length <= 2048.
Uri? validateExternalHttpsUrl(String raw) {
  if (raw.isEmpty || raw.length > 2048) return null;
  if (_controlOrSpace.hasMatch(raw)) return null;
  if (raw.contains('\\') || raw.toLowerCase().contains('%5c')) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@') ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    return null;
  }
  final normalized = uri.toString();
  if (normalized.length > 2048 ||
      _controlOrSpace.hasMatch(normalized) ||
      normalized.contains('"')) {
    return null;
  }
  return uri;
}

/// Validates [raw] with [validateExternalHttpsUrl] and opens it via the
/// platform browser launcher. Returns `false` without launching if rejected.
Future<bool> openExternalUrl(String raw) async {
  final uri = validateExternalHttpsUrl(raw);
  if (uri == null) return false;
  return platform.launchExternalHttpsUrl(uri);
}
