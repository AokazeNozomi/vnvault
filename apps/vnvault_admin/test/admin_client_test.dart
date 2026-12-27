import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vnvault_admin/core/json.dart';
import 'package:vnvault_admin/core/operations.dart';
import 'package:vnvault_admin/core/translations.g.dart';
import 'package:vnvault_admin/features/auth/admin_client.dart';
import 'package:vnvault_admin/features/extensions/extensions_model.dart';
import 'package:vnvault_admin/features/keys/keys_model.dart';
import 'package:vnvault_admin/features/library/library_model.dart';
import 'package:vnvault_admin/features/overview/overview_model.dart';
import 'package:vnvault_admin/ui/error_reason.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'support/admin_harness.dart';

void main() {
  test(
    'errorReason maps AdminMessageException, AdminError and RPC HTTP statuses',
    () async {
      expect(
        errorReason(const AdminMessageException('Custom localized message')),
        'Custom localized message',
      );
      expect(errorReason(const AdminError(401)), t.common.expired);
      expect(errorReason(const AdminError(403)), t.common.forbidden);
      expect(errorReason(const AdminError(429)), t.common.tooManyRequests);
      expect(errorReason(const AdminError(503)), t.common.unavailable);
      expect(errorReason(const AdminError(400)), t.common.badRequest);
      expect(
        errorReason(ServerpodClientBadRequest('stale_extension_review')),
        t.common.staleExtensionReview,
      );
      expect(
        errorReason(ServerpodClientBadRequest('other')),
        t.common.badRequest,
      );

      for (final (code, expected) in [
        (401, t.common.expired),
        (403, t.common.forbidden),
        (429, t.common.tooManyRequests),
        (503, t.common.unavailable),
        (400, t.common.badRequest),
      ]) {
        final api = Admin(
          origin,
          onExpired: () {},
          httpClient: MockClient((_) async => http.Response('err', code)),
        );
        addTearDown(api.close);
        Object? caught;
        try {
          await api.execute(Operation.overview);
        } on Object catch (error) {
          caught = error;
        }
        expect(caught, isA<ServerpodClientHttpException>());
        expect(errorReason(caught!), expected);
      }
    },
  );

  test('Admin.close works cleanly before any RPC call', () {
    final server = Harness();
    expect(server.api.close, returnsNormally);
    expect(server.requests, isEmpty);
  });

  test('a rejected session signals expiry and rejects the request', () async {
    final server = Harness(signedIn: false);
    addTearDown(server.api.close);
    await expectLater(server.api.keys(), throwsA(isA<AdminError>()));
    expect(server.expired, isTrue);
  });

  test('malformed JSON responses and model fields throw FormatException', () async {
    final api = Admin(
      origin,
      onExpired: () {},
      httpClient: MockClient((req) async {
        if (req.url.path == '/auth/status') {
          return http.Response('["not-an-object"]', 200);
        }
        return http.Response('"not-an-object"', 200);
      }),
    );
    addTearDown(api.close);
    await expectLater(api.status(), throwsFormatException);
    await expectLater(api.execute(Operation.overview), throwsFormatException);

    expect(() => decodeJsonObject('[1,2]'), throwsFormatException);
    expect(
      () => AdminOverview.fromJson({'storage': 'bad'}),
      throwsFormatException,
    );
    expect(
      () => CoverPreview.fromJson({'index': '0', 'count': 1}),
      throwsFormatException,
    );
    expect(
      () => ExtensionCatalog.fromJson({
        'repositories': [123],
      }),
      throwsFormatException,
    );
    expect(
      () => CreatedApiKey.fromJson({'id': 'k1', 'token': 42}),
      throwsFormatException,
    );
    expect(() => CreatedApiKey.fromJson({'id': 'k1'}), throwsFormatException);
  });
}
