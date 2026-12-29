import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/core/json.dart';
import 'package:vnvault/features/downloads/downloads_model.dart';
import 'package:vnvault/features/extensions/extensions_model.dart';
import 'package:vnvault/features/stores/stores_model.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/admin_error.dart';
import 'package:vnvault_client/vnvault_client.dart';

void main() {
  test(
    'errorReason maps AdminMessageException, AdminStatusError, and RPC HTTP statuses',
    () {
      expect(
        errorReason(const AdminMessageException('Custom localized message')),
        'Custom localized message',
      );
      expect(errorReason(const AdminStatusError(401)), t.adminExpired);
      expect(errorReason(const AdminStatusError(403)), t.adminForbidden);
      expect(errorReason(const AdminStatusError(429)), t.adminTooManyRequests);
      expect(errorReason(const AdminStatusError(503)), t.adminUnavailable);
      expect(errorReason(const AdminStatusError(400)), t.adminBadRequest);
      expect(
        errorReason(ServerpodClientBadRequest('stale_extension_review')),
        t.staleExtensionReview,
      );
      expect(
        errorReason(ServerpodClientBadRequest('other')),
        t.adminBadRequest,
      );
      expect(
        errorReason(ServerpodClientBadRequest('steam_session_required')),
        t.downloadSteamSessionRequired,
      );
      expect(
        errorReason(ServerpodClientBadRequest('content_denied')),
        t.downloadContentDenied,
      );
      expect(
        errorReason(ServerpodClientBadRequest('repository_in_use')),
        t.repoInUseError,
      );
      expect(
        errorReason(ServerpodClientBadRequest('repository_already_exists')),
        t.repoAlreadyExistsError,
      );
      expect(
        localizedDownloadFailure('store_session_expired'),
        t.downloadStoreSessionExpired,
      );
      expect(
        localizedDownloadFailure('dlsite_challenge_required'),
        t.downloadDlsiteChallengeRequired,
      );

      for (final (code, expected) in [
        (401, t.adminExpired),
        (403, t.adminForbidden),
        (429, t.adminTooManyRequests),
        (503, t.adminUnavailable),
        (400, t.adminBadRequest),
      ]) {
        expect(errorReason(AdminStatusError(code)), expected);
      }
    },
  );

  test('malformed JSON responses and model fields throw FormatException', () {
    expect(() => decodeJsonObject('[1,2]'), throwsFormatException);
    expect(
      () => AdminOverview.fromJson({'storage': 'bad'}),
      throwsFormatException,
    );
    expect(
      () => ExtensionCatalog.fromJson({
        'repositories': [123],
      }),
      throwsFormatException,
    );
    expect(
      () => StoreCredentialSaveResult.fromJson({
        'twoFactorRequired': true,
        'state': '',
      }),
      throwsFormatException,
    );
  });

  test('ExtensionCatalog parses explicit repositoryDetails/allowedHosts and synthesizes fallback details', () {
    final fallback = ExtensionCatalog.fromJson({
      'repositories': ['bundled', 'https://env.example/index.json'],
    });
    expect(fallback.detailFor('bundled')?.source, 'bundled');
    expect(fallback.detailFor('bundled')?.removable, isFalse);
    expect(fallback.detailFor('https://env.example/index.json')?.source, 'env');
    expect(
      fallback.detailFor('https://env.example/index.json')?.removable,
      isFalse,
    );
    expect(fallback.allowedHosts, isEmpty);

    final explicit = ExtensionCatalog.fromJson({
      'repositories': ['bundled', 'https://ui.example/index.json'],
      'repositoryDetails': [
        {'url': 'bundled', 'source': 'bundled', 'removable': false},
        {
          'url': 'https://ui.example/index.json',
          'source': 'ui',
          'hosts': ['api.ui.example', 'cdn.ui.example'],
          'removable': true,
        },
      ],
      'allowedHosts': ['api.ui.example', 'cdn.ui.example'],
    });
    final uiDetail = explicit.detailFor('https://ui.example/index.json');
    expect(uiDetail?.source, 'ui');
    expect(uiDetail?.removable, isTrue);
    expect(uiDetail?.hosts, ['api.ui.example', 'cdn.ui.example']);
    expect(explicit.allowedHosts, ['api.ui.example', 'cdn.ui.example']);
  });
}
