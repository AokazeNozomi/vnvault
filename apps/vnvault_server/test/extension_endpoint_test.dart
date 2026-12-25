import 'dart:convert';

import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/admin/admin_endpoint.dart';
import 'package:vnvault_server/src/extensions/extension_endpoint.dart';

class _Session implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

void main() {
  for (final action in [
    'installApproved',
    'configureApproved',
    'credentialApproved',
  ]) {
    final install = action == 'installApproved';
    final operationField = switch (action) {
      'installApproved' => 'url',
      'configureApproved' => 'action',
      _ => 'credential',
    };
    final request = <String, Object?>{
      'id': 'metadata-vndb',
      'expectedApproval': 'a' * 64,
      'expectedRevision': 'b' * 64,
      if (install) 'expectedDigest': 'c' * 64,
      operationField: switch (action) {
        'installApproved' => 'bundled',
        'configureApproved' => 'remove',
        _ => 'private-marker',
      },
    };

    Future<void> rejected(String payload, String message) => expectLater(
      AdminEndpoint().execute(_Session(), action, payload),
      throwsA(
        isA<InvalidParametersException>().having(
          (e) => e.message,
          'safe response',
          message,
        ),
      ),
    );

    test(
      '$action rejects missing and invalid review fields before I/O',
      () async {
        const stale = 'stale_extension_review';
        for (final field in [
          'expectedApproval',
          'expectedRevision',
          if (install) 'expectedDigest',
        ]) {
          await rejected(jsonEncode({...request}..remove(field)), stale);
          for (final bad in <Object?>[
            if (!(install && field == 'expectedRevision')) null,
            '',
            'a' * 63,
            'x' * 64,
            1,
            false,
            <String>[],
            <String, String>{},
          ]) {
            await rejected(jsonEncode({...request, field: bad}), stale);
          }
        }
      },
    );

    test(
      '$action rejects malformed operation data without echoing it',
      () async {
        const invalid = 'Invalid extension operation';
        for (final payload in [
          '{"credential":"private-marker"',
          'null',
          '[]',
        ]) {
          await rejected(payload, invalid);
        }
        for (final field in ['id', operationField]) {
          await rejected(jsonEncode({...request}..remove(field)), invalid);
          for (final bad in <Object?>[
            null,
            2,
            false,
            if (field != 'credential') '',
          ]) {
            await rejected(jsonEncode({...request, field: bad}), invalid);
          }
        }
        if (install) {
          // Explicit null is a valid review for a fresh installation. The
          // malformed URL must still be rejected as an operation parameter.
          await rejected(
            jsonEncode({...request, 'expectedRevision': null, 'url': false}),
            invalid,
          );
        }
      },
    );
  }

  test('legacy RPC cannot install a changed manifest without review', () async {
    final endpoint = ExtensionEndpoint();
    for (final url in ['bundled', 'https://repo.test/index.json']) {
      await expectLater(
        endpoint.install(_Session(), url, 'metadata-vndb'),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'migration',
            contains('installApproved'),
          ),
        ),
      );
    }
  });

  test('legacy RPC cannot set or clear a credential by provider ID', () async {
    for (final secret in ['credential-marker', '']) {
      await expectLater(
        ExtensionEndpoint().credential(_Session(), 'metadata-vndb', secret),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'migration',
            contains('credentialApproved'),
          ),
        ),
      );
    }
  });

  test('legacy RPC cannot change or remove an installation by ID', () async {
    for (final action in ['enable', 'disable', 'remove']) {
      await expectLater(
        ExtensionEndpoint().configure(_Session(), 'metadata-vndb', action),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'migration',
            contains('configureApproved'),
          ),
        ),
      );
    }
  });
}
