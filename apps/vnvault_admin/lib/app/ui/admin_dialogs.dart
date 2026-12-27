import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show ServerpodClientBadRequest, ServerpodClientHttpException;

import '../../core/translations.g.dart';
import '../admin_client.dart';
import 'admin_chrome.dart';

const _downloadFailureCodes = [
  'steam_session_required',
  'steam_app_unavailable',
  'store_session_expired',
  'dlsite_challenge_required',
  'content_denied',
  'quota_exceeded',
  'timeout',
  'failed',
];

String? localizedDownloadFailure(String? code) => switch (code) {
  'steam_session_required' => t.common.downloadSteamSessionRequired,
  'steam_app_unavailable' => t.common.downloadSteamAppUnavailable,
  'store_session_expired' => t.common.downloadStoreSessionExpired,
  'dlsite_challenge_required' => t.common.downloadDlsiteChallengeRequired,
  'content_denied' => t.common.downloadContentDenied,
  'quota_exceeded' => t.common.downloadQuotaExceeded,
  'timeout' => t.common.downloadTimeout,
  'failed' => t.common.downloadFailed,
  _ => null,
};

String? badRequestFailureCode(Object error) {
  if (error is! ServerpodClientBadRequest) return null;
  for (final code in _downloadFailureCodes) {
    if (error.message == ServerpodClientBadRequest(code).message) {
      return code;
    }
  }
  return null;
}

String errorReason(Object error) {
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

void notify(BuildContext context, String message, {bool error = false}) {
  final bar = ScaffoldMessenger.of(context);
  bar
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: error ? fault : ink,
        content: Text(message, style: const TextStyle(color: Colors.white)),
      ),
    );
}

Future<bool> confirm(
  BuildContext context,
  String label,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        scrollable: true,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.common.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> prompt(
  BuildContext context,
  String title,
  String label, {
  String? initial,
  bool secret = false,
  int lines = 1,
  String? hint,
  String? description,
  String? Function(String text)? validate,
}) async {
  var value = initial ?? '';
  final key = GlobalKey<FormState>();
  return showDialog<String>(
    context: context,
    builder: (context) {
      void accept() {
        if (key.currentState!.validate()) Navigator.pop(context, value.trim());
      }

      return AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (description != null) ...[
                  Text(description),
                  const SizedBox(height: 20),
                ],
                TextFormField(
                  initialValue: value,
                  autofocus: true,
                  decoration: InputDecoration(labelText: label, hintText: hint),
                  obscureText: secret,
                  enableSuggestions: false,
                  autocorrect: false,
                  maxLines: lines,
                  onChanged: (text) => value = text,
                  onFieldSubmitted: lines == 1 ? (_) => accept() : null,
                  validator: (text) => text == null || text.trim().isEmpty
                      ? t.common.valueRequired
                      : validate?.call(text.trim()),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.common.cancel),
          ),
          FilledButton(onPressed: accept, child: Text(t.common.confirm)),
        ],
      );
    },
  );
}
