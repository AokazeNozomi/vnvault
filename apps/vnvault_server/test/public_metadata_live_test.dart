import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';

import 'support/test_folder.dart';

/// Permit one reviewed public metadata request per operation. Exercise the
/// production transport and worker without sending credentials or fetching art.
class _PublicMetadata extends ProviderTransport {
  Uri? next;

  @override
  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) {
    if (authorization != null || uri != next) {
      throw StateError('Unexpected request in public metadata test');
    }
    next = null;
    return super.read(
      uri,
      body: body,
      contentType: contentType,
      headers: headers,
      limit: limit,
    );
  }
}

String _fields(Json item) {
  final fields = item.keys.where((key) {
    final value = item[key];
    return value != null &&
        value != '' &&
        (value is! List<dynamic> || value.isNotEmpty);
  }).toList()..sort();
  return fields.join(', ');
}

void main() {
  group(
    'public metadata',
    () {
      late Directory state;
      late _PublicMetadata transport;

      Extensions manager({bool standardOnly = true}) {
        final executable = Platform.environment['EXTENSION_WORKER'] ?? '';
        expect(
          Platform.isLinux && File(executable).existsSync(),
          isTrue,
          reason: 'Set EXTENSION_WORKER to the Linux QuickJS executable.',
        );
        return Extensions(
          root: state,
          bundled: Directory(
            Platform.environment['EXTENSION_BUNDLED'] ?? '../../extensions',
          ),
          worker: ExtensionWorker(executable),
          transport: transport,
          standardOnly: standardOnly,
        );
      }

      setUp(() async {
        state = testFolder('metadata-live-');
        transport = _PublicMetadata();
      });

      test('Bangumi public game search and exact details', () async {
        const provider = 'metadata-bangumi';
        const query = 'planetarian';
        final providers = manager();
        await providers.install('bundled', provider);
        transport.next = Uri.parse(
          'https://api.bgm.tv/v0/search/subjects?limit=25&offset=0',
        );
        final search = await providers.invoke(provider, 'search', {
          'query': query,
          'page': 1,
        });
        expect(transport.next, isNull);
        final items = (search['items'] as List<dynamic>).cast<Json>();
        final eligible = items
            .where(
              (game) =>
                  (game['title'] as String).toLowerCase().contains(query) &&
                  game['isAdult'] == false,
            )
            .toList();
        stdout.writeln(
          'Bangumi search returned ${items.length} games and ${eligible.length} eligible matches.',
        );
        expect(eligible.length, greaterThan(0));
        final id = eligible.first['id'] as String;
        expect(id, matches(r'^[1-9]\d*$'));
        transport.next = Uri.https('api.bgm.tv', '/v0/subjects/$id');
        final detail = await providers.invoke(provider, 'details', {'id': id});
        expect(transport.next, isNull);
        expect(detail['id'], id);
        expect(detail['title'] == eligible.first['title'], isTrue);
        expect(detail['isAdult'], isFalse);
        stdout.writeln(
          'Bangumi returned one exact match with fields ${_fields(detail)}.',
        );
      });

      for (final id in ['VJ003594', 'RJ01520493', 'VJ002737']) {
        test('DLsite exact product lookup $id', () async {
          const provider = 'metadata-dlsite';
          // The three public product IDs include entries normally hidden by
          // the standard-only filter.
          final providers = manager(standardOnly: false);
          await providers.install('bundled', provider);
          transport.next = Uri.parse(
            'https://www.dlsite.com/home/api/=/product.json?workno=$id',
          );
          final item = await providers.invoke(provider, 'details', {'id': id});
          expect(transport.next, isNull);
          expect(item['id'], id);
          if (item['available'] == false) {
            expect(item['reason'], 'unavailable');
            stdout.writeln('DLsite $id returned no exact match.');
          } else {
            expect(item['available'], isTrue);
            expect((item['title'] as String).trim().isNotEmpty, isTrue);
            expect(item['original'] == item['title'], isTrue);
            final link = (item['links'] as List<dynamic>).cast<Json>().single;
            expect(
              (link['url'] as String).endsWith('/product_id/$id.html'),
              isTrue,
            );
            stdout.writeln(
              'DLsite $id returned one exact match with fields ${_fields(item)}.',
            );
          }
        });
      }
    },
    skip: Platform.environment['VNVAULT_TEST_PUBLIC_METADATA'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
