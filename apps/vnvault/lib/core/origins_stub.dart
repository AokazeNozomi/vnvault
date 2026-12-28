Uri validateStreamEndpointUri(Uri uri) {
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
