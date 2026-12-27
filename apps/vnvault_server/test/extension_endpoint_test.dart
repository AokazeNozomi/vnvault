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
  test('unknown admin calls and malformed payloads fail before I/O', () async {
    for (final (action, payload) in [
      ('jobs', '{}'),
      ('unknown-private-marker', '{"credential":"private-marker"}'),
      ('overview', '{"credential":"private-marker"'),
      ('rescan', 'null'),
      ('overview', '[]'),
      ('patches', '{"id":"1"}'),
      ('compose', '{"id":1,"patch":false}'),
      ('inbox', '{"page":0}'),
      ('match', '{"vndbId":"v42"}'),
      ('match', '{"id":1,"vndbId":"v0"}'),
      ('override', '{"title":"  ","id":1}'),
      ('previewCover', '{"id":1,"game":"3"}'),
      ('removeCover', '{"id":1,"version":{}}'),
      ('saveCover', '{"id":1,"index":0,"game":"3","digest":null}'),
      ('import', '{"matches":[{"folder":"A","vndbId":"v1"},false]}'),
      ('import', '{"matches":[{"folder":"A","vndbId":"v01"}]}'),
      ('detach', '{"id":"host","generation":123}'),
      ('stop', '{"id":"host"}'),
      ('cancelDownload', '{"id":null}'),
      ('retryDownload', '{"id":3}'),
      ('download', '{"id":"store-itch","productId":"1"}'),
      (
        'queueDownloads',
        jsonEncode({
          'id': 'store-itch',
          'snapshot': 'a' * 64,
          'productIds': ['1', 2],
        }),
      ),
      ('verifyStaged', '{"id":"${'a' * 32}","sha256":false}'),
      ('removeStaged', '{"id":"${'a' * 32}","stamp":3}'),
      ('cancelDownload', '{"id":"not-hex"}'),
      ('retryDownload', '{"id":"not-hex"}'),
      ('verifyStaged', '{"id":"not-hex","sha256":"${'b' * 64}","stamp":"${'c' * 64}"}'),
      ('download', '{"id":"metadata-vndb","snapshot":"${'a' * 64}","productId":"1"}'),
      ('startStoreOAuth', '{"id":"metadata-vndb"}'),
      (
        'queueDownloads',
        jsonEncode({
          'id': 'store-itch',
          'snapshot': 'a' * 64,
          'productIds': ['1', '1'],
        }),
      ),
      (
        'queueDownloads',
        jsonEncode({
          'id': 'store-itch',
          'snapshot': 'a' * 64,
          'productIds': [for (var i = 0; i < 101; i++) '$i'],
        }),
      ),
      (
        'promoteStaged',
        jsonEncode({
          'id': 'a' * 32,
          'sha256': 'b' * 64,
          'stamp': 'c' * 64,
          'destinationKind': 'patch',
          'targetName': 'bad.zip',
          'entryId': 1,
        }),
      ),
      (
        'promoteStaged',
        jsonEncode({
          'id': 'a' * 32,
          'sha256': 'b' * 64,
          'stamp': 'c' * 64,
          'destinationKind': 'patch',
          'targetName': 'bad.vvpatch',
          'entryId': 1,
        }),
      ),
    ]) {
      await expectLater(
        AdminEndpoint().execute(_Session(), action, payload),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'safe response',
            'Invalid admin operation',
          ),
        ),
        reason: action,
      );
    }
  });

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

  test('ExtensionEndpoint.invoke rejects invalid extension IDs before I/O', () async {
    for (final badId in ['', '../etc', 'metadata_vndb', 'unknown-test', 'Store-Steam']) {
      await expectLater(
        ExtensionEndpoint().invoke(_Session(), badId, 'search', '{}'),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'sanitized',
            'Invalid extension input',
          ),
        ),
        reason: badId,
      );
    }
  });

  test('ExtensionEndpoint.invoke rejects malformed or non-object JSON without echoing input', () async {
    for (final raw in ['{"secret":"marker"', 'null', '[]', '"str"', '42']) {
      await expectLater(
        ExtensionEndpoint().invoke(_Session(), 'metadata-vndb', 'search', raw),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'sanitized',
            'Invalid extension input',
          ),
        ),
        reason: raw,
      );
    }
  });

  test('ExtensionEndpoint.invoke rejects invalid account parameter types and slugs', () async {
    for (final raw in [
      '{"query":"x","account":"Upper"}',
      '{"query":"x","account":"-bad"}',
      '{"query":"x","account":""}',
      '{"query":"x","account":123}',
      '{"query":"x","account":null}',
    ]) {
      await expectLater(
        ExtensionEndpoint().invoke(_Session(), 'store-steam', 'cached', raw),
        throwsA(
          isA<InvalidParametersException>().having(
            (e) => e.message,
            'sanitized',
            'Invalid extension input',
          ),
        ),
        reason: raw,
      );
    }
  });
}
