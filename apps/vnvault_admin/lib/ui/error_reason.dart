/// Maps client, RPC, and validation errors to localized operator-facing text.
library;

import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show ServerpodClientBadRequest, ServerpodClientHttpException;

import '../core/operations.dart';
import '../core/translations.g.dart';

/// Carries an already-localized operator message through error-handling paths.
final class AdminMessageException implements Exception {
  const AdminMessageException(this.message);
  final String message;
}

String? localizedDownloadFailure(String? code) =>
    switch (DownloadFailureReason.fromCode(code)) {
      DownloadFailureReason.steamSessionRequired =>
        t.common.downloadSteamSessionRequired,
      DownloadFailureReason.steamAppUnavailable =>
        t.common.downloadSteamAppUnavailable,
      DownloadFailureReason.storeSessionExpired =>
        t.common.downloadStoreSessionExpired,
      DownloadFailureReason.twoFactorInvalid =>
        t.common.downloadTwoFactorInvalid,
      DownloadFailureReason.twoFactorExpired =>
        t.common.downloadTwoFactorExpired,
      DownloadFailureReason.dlsiteChallengeRequired =>
        t.common.downloadDlsiteChallengeRequired,
      DownloadFailureReason.contentDenied => t.common.downloadContentDenied,
      DownloadFailureReason.quotaExceeded => t.common.downloadQuotaExceeded,
      DownloadFailureReason.timeout => t.common.downloadTimeout,
      DownloadFailureReason.failed => t.common.downloadFailed,
      null => null,
    };

String? badRequestFailureCode(Object error) {
  if (error is! ServerpodClientBadRequest) return null;
  for (final reason in DownloadFailureReason.values) {
    if (error.message == ServerpodClientBadRequest(reason.code).message) {
      return reason.code;
    }
  }
  return null;
}

String errorReason(Object error) {
  if (error is AdminMessageException) return error.message;
  if (error is ServerpodClientBadRequest &&
      error.message ==
          ServerpodClientBadRequest('stale_extension_review').message) {
    return t.common.staleExtensionReview;
  }
  final failure = localizedDownloadFailure(badRequestFailureCode(error));
  if (failure != null) return failure;
  final status = switch (error) {
    AdminError(:final status) => status,
    ServerpodClientHttpException(:final statusCode) => statusCode,
    _ => null,
  };
  return switch (status) {
    401 => t.common.expired,
    403 => t.common.forbidden,
    429 => t.common.tooManyRequests,
    503 => t.common.unavailable,
    400 => t.common.badRequest,
    _ => t.common.error,
  };
}
