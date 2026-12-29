/// Maps client, RPC, and validation errors to localized operator-facing text.
library;

import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show ServerpodClientBadRequest, ServerpodClientHttpException;

import '../i18n/strings.g.dart';

/// Carries an HTTP status error returned by server auth/admin endpoints.
class AdminStatusError implements Exception {
  const AdminStatusError(this.status);
  final int status;
}

/// Carries an already-localized message through error-handling paths.
final class AdminMessageException implements Exception {
  const AdminMessageException(this.message);
  final String message;
}

String? localizedDownloadFailure(String? code, [Translations? strings]) {
  final s = strings ?? t;
  return switch (DownloadFailureReason.fromCode(code)) {
    DownloadFailureReason.steamSessionRequired =>
      s.downloadSteamSessionRequired,
    DownloadFailureReason.steamAppUnavailable => s.downloadSteamAppUnavailable,
    DownloadFailureReason.storeSessionExpired => s.downloadStoreSessionExpired,
    DownloadFailureReason.twoFactorInvalid => s.downloadTwoFactorInvalid,
    DownloadFailureReason.twoFactorExpired => s.downloadTwoFactorExpired,
    DownloadFailureReason.dlsiteChallengeRequired =>
      s.downloadDlsiteChallengeRequired,
    DownloadFailureReason.contentDenied => s.downloadContentDenied,
    DownloadFailureReason.quotaExceeded => s.downloadQuotaExceeded,
    DownloadFailureReason.timeout => s.downloadTimeout,
    DownloadFailureReason.failed => s.downloadFailed,
    null => null,
  };
}

String? badRequestFailureCode(Object error) {
  if (error is! ServerpodClientBadRequest) return null;
  for (final reason in DownloadFailureReason.values) {
    if (error.message == ServerpodClientBadRequest(reason.code).message) {
      return reason.code;
    }
  }
  return null;
}

String errorReason(Object error, [Translations? strings]) {
  final s = strings ?? t;
  if (error is AdminMessageException) return error.message;
  if (error is ServerpodClientBadRequest) {
    if (error.message ==
        ServerpodClientBadRequest('stale_extension_review').message) {
      return s.staleExtensionReview;
    }
    if (error.message ==
        ServerpodClientBadRequest('repository_in_use').message) {
      return s.repoInUseError;
    }
    if (error.message ==
        ServerpodClientBadRequest('repository_already_exists').message) {
      return s.repoAlreadyExistsError;
    }
  }
  final failure = localizedDownloadFailure(badRequestFailureCode(error), s);
  if (failure != null) return failure;
  final status = switch (error) {
    AdminStatusError(:final status) => status,
    ServerpodClientHttpException(:final statusCode) => statusCode,
    _ => null,
  };
  return switch (status) {
    401 => s.adminExpired,
    403 => s.adminForbidden,
    429 => s.adminTooManyRequests,
    503 => s.adminUnavailable,
    400 => s.adminBadRequest,
    _ => s.adminError,
  };
}
