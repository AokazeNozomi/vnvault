import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/extension_endpoint.dart';

class _Session implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

void main() {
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
