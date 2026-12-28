import 'web_navigation_io.dart'
    if (dart.library.js_interop) 'web_navigation_web.dart'
    as platform;

/// Navigates the current browser tab to a same-origin URL (e.g. `/auth/oidc/login`).
/// Returns `false` on non-web platforms or if [uri] is not safe/same-origin.
bool navigateSameOrigin(Uri uri, {Uri? baseUri}) {
  final base = baseUri ?? Uri.base;
  final resolved = uri.hasScheme ? uri : base.resolveUri(uri);
  if (resolved.userInfo.isNotEmpty ||
      (resolved.scheme != 'https' &&
          !(resolved.scheme == 'http' &&
              (resolved.host == '127.0.0.1' ||
                  resolved.host == '::1' ||
                  resolved.host == 'localhost'))) ||
      resolved.origin != base.origin) {
    return false;
  }
  return platform.assignLocation(resolved.toString());
}
