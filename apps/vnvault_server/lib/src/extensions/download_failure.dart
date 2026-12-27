/// Fixed, non-secret download failure reasons safe to expose over RPC and in
/// job history without leaking paths, provider payloads, or credentials.
enum DownloadFailureReason {
  steamSessionRequired('steam_session_required'),
  steamAppUnavailable('steam_app_unavailable'),
  storeSessionExpired('store_session_expired'),
  dlsiteChallengeRequired('dlsite_challenge_required'),
  contentDenied('content_denied'),
  quotaExceeded('quota_exceeded'),
  timeout('timeout'),
  failed('failed');

  const DownloadFailureReason(this.code);
  final String code;

  static DownloadFailureReason? fromCode(String? code) {
    if (code == null) return null;
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

final class DownloadFailureException implements Exception {
  const DownloadFailureException(this.reason);
  final DownloadFailureReason reason;

  @override
  String toString() => reason.code;
}
