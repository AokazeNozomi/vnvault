import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:serverpod/serverpod.dart' show InvalidParametersException, Session;
import 'package:test/test.dart';
import 'package:vnvault_server/src/admin/admin_endpoint.dart';
import 'package:vnvault_server/src/admin/commands.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/extensions/storage/repository_registry.dart';
import 'package:vnvault_server/src/extensions/storage/secret_store.dart';
import 'package:vnvault_server/src/extensions/storage/store_catalog_cache.dart';

import 'support/extension_fixtures.dart';
import 'support/test_folder.dart';

class _Session implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

void main() {
  final worker = extensionWorker();
  final linux = hasNativeWorker(worker);
  final sources = extensionSources();
  final bundled = hasBundledExtensions(sources);

  group('Third-party extension repositories', () {
    test('validateRepositoryUrl and validateApprovedHosts enforce strict HTTPS rules', () {
      expect(
        validateRepositoryUrl('  https://Ext.Example.ORG:443/repo/index.json  '),
        'https://ext.example.org/repo/index.json',
      );
      for (final bad in [
        '',
        'bundled',
        'http://ext.example.org/index.json',
        'https://ext.example.org/repo.json',
        'https://ext.example.org/index.json?x=1',
        'https://ext.example.org/index.json#frag',
        'https://user:pass@ext.example.org/index.json',
        'https://ext.example.org:8443/index.json',
        'https://127.0.0.1/index.json',
        r'https://ext.example.org/a\b/index.json',
      ]) {
        expect(() => validateRepositoryUrl(bad), throwsFormatException, reason: bad);
      }

      expect(
        validateApprovedHosts([' CDN.Example.org ', 'api.example.org', 'cdn.example.org']),
        ['api.example.org', 'cdn.example.org'],
      );
      for (final bad in ['', '127.0.0.1', 'https://a.example.org', 'bad host.com']) {
        expect(() => validateApprovedHosts([bad]), throwsFormatException, reason: bad);
      }
    });

    test('ExtensionRepositoryRegistry persists, rejects duplicates, and removes cleanly', () async {
      final root = testFolder('repo-reg-');
      final secrets = ExtensionSecretStore(root: root);
      final registry = ExtensionRepositoryRegistry(secrets);

      expect(await registry.list(), isEmpty);
      await registry.add(
        const ThirdPartyRepositoryRecord(
          url: 'https://plugins.example.org/index.json',
          hosts: ['api.example.org'],
        ),
      );
      await expectLater(
        registry.add(
          const ThirdPartyRepositoryRecord(
            url: 'https://plugins.example.org/index.json',
            hosts: ['api.example.org'],
          ),
        ),
        throwsA(isA<FormatException>().having((e) => e.message, 'msg', 'repository_already_exists')),
      );
      expect(
        (await registry.list()).single.toJson(),
        {
          'url': 'https://plugins.example.org/index.json',
          'hosts': ['api.example.org'],
        },
      );
      await registry.remove('https://plugins.example.org/index.json');
      expect(await registry.list(), isEmpty);
      expect(await File(p.join(root.path, 'repositories.json')).exists(), isFalse);
      await expectLater(
        registry.remove('https://plugins.example.org/index.json'),
        throwsFormatException,
      );
    });

    test('Extensions preview, add, install, reload, and block removing env or in-use repos', () async {
      final temp = testFolder('repo-ext-');
      final root = Directory(p.join(temp.path, 'state'));
      final transport = FakeTransport();
      const envRepo = 'https://env.example.org/index.json';
      const uiRepo = 'https://community.example.org/ext/index.json';
      const script = '(api, op, input) => ({ ok: true })';
      final digest = sha256.convert(utf8.encode(script)).toString();
      final indexJson = jsonEncode({
        'schema': 1,
        'extensions': [
          {
            'id': 'metadata-community',
            'kind': 'metadata',
            'name': 'Community',
            'version': '1.0.0',
            'hosts': ['api.community.example', 'cdn.shared.example'],
            'authHost': 'api.community.example',
            'isAdult': false,
            'sha256': digest,
          },
          {
            'id': 'metadata-adult',
            'kind': 'metadata',
            'name': 'Adult Only',
            'version': '1.0.0',
            'hosts': ['adult.example.org'],
            'authHost': null,
            'isAdult': true,
            'sha256': digest,
          },
        ],
      });
      transport.route = (uri, _) async {
        if (uri.toString() == uiRepo) return indexJson;
        if (uri.toString().endsWith('/sources/metadata-community.js')) return script;
        throw StateError('Unexpected $uri');
      };

      final ext = Extensions(
        root: root,
        bundled: temp,
        worker: ExtensionWorker(''),
        repositories: {envRepo},
        allowedHosts: {'cdn.shared.example'},
        standardOnly: true,
        transport: transport,
        secretKey: SecretKey(List.filled(32, 9)),
      );

      final preview = await ext.previewRepository(uiRepo);
      expect(preview['url'], uiRepo);
      expect(preview['alreadyConfigured'], isFalse);
      // Adult extension hidden under standardOnly.
      expect((preview['extensions'] as List).length, 1);
      expect(preview['declaredHosts'], ['api.community.example', 'cdn.shared.example']);
      expect(preview['newHosts'], ['api.community.example']);

      // Env repository cannot be duplicated or removed.
      await expectLater(
        ext.addRepository(envRepo, const []),
        throwsA(isA<FormatException>().having((e) => e.message, 'msg', 'repository_already_exists')),
      );
      await expectLater(ext.removeRepository(envRepo), throwsStateError);

      await ext.addRepository(uiRepo, ['api.community.example', 'cdn.community.example']);

      // Persists across fresh Extensions instance reload.
      final reloaded = Extensions(
        root: root,
        bundled: temp,
        worker: ExtensionWorker(''),
        repositories: {envRepo},
        allowedHosts: {'cdn.shared.example'},
        standardOnly: true,
        transport: transport,
        secretKey: SecretKey(List.filled(32, 9)),
      );
      final catalog = await reloaded.catalog();
      expect(catalog['repositories'], ['bundled', envRepo, uiRepo]);
      expect(catalog['allowedHosts'], ['api.community.example', 'cdn.community.example', 'cdn.shared.example']);
      final details = (catalog['repositoryDetails'] as List<Json>);
      expect(details.singleWhere((d) => d['url'] == uiRepo)['removable'], isTrue);
      expect(details.singleWhere((d) => d['url'] == envRepo)['removable'], isFalse);

      // Install from UI repo works; removing while installed fails with repository_in_use.
      await reloaded.install(uiRepo, 'metadata-community');
      await expectLater(
        reloaded.removeRepository(uiRepo),
        throwsA(isA<StateError>().having((e) => e.message, 'msg', 'repository_in_use')),
      );
      await reloaded.configure('metadata-community', 'remove');
      await reloaded.removeRepository(uiRepo);
      expect((await reloaded.catalog())['repositories'], ['bundled', envRepo]);
    });

    test('Admin commands validate previewRepository, addRepository, and removeRepository', () async {
      final cmd = parseAdminCommand(
        'addRepository',
        jsonEncode({
          'url': 'https://example.org/index.json',
          'hosts': ['api.example.org'],
        }),
      );
      expect(cmd, isA<AddRepositoryCommand>());
      for (final (action, payload) in [
        ('previewRepository', '{"url":""}'),
        ('removeRepository', '{"url":123}'),
        ('addRepository', '{"url":"https://example.org/index.json","hosts":"bad"}'),
        (
          'addRepository',
          jsonEncode({
            'url': 'https://example.org/index.json',
            'hosts': [for (var i = 0; i < 33; i++) 'h$i.example.org'],
          }),
        ),
      ]) {
        await expectLater(
          AdminEndpoint().execute(_Session(), action, payload),
          throwsA(
            isA<InvalidParametersException>().having(
              (e) => e.message,
              'safe message',
              'Invalid admin operation',
            ),
          ),
          reason: action,
        );
      }
    });
  });

  group('StoreCatalogCache.findCachedProduct', () {
    test('returns cached product, tracks file invalidation, and fails closed on missing secret', () async {
      final root = testFolder('cat-lookup-');
      final secrets = ExtensionSecretStore(
        root: root,
        secretKey: SecretKey(List.filled(32, 4)),
      );
      final cache = StoreCatalogCache(secrets: secrets, standardOnly: true);
      final data = <String, dynamic>{
        'id': 'store-dlsite',
        'kind': 'store',
        'repository': 'bundled',
        'authHost': 'www.dlsite.com',
        'hosts': ['www.dlsite.com'],
        'enabled': true,
        'approval': 'a' * 64,
      };
      await secrets.writeCredential(data, 'tok');
      await cache.loadOrRefresh(
        data,
        true,
        1,
        run: (_, _) async => {
          'items': [
            {'id': 'RJ01014447', 'title': 'Sample', 'isAdult': false},
          ],
          'more': false,
        },
      );
      expect(
        await cache.findCachedProduct(data, 'RJ01014447'),
        containsPair('title', 'Sample'),
      );
      expect(await cache.findCachedProduct(data, 'RJ999999'), isNull);

      await cache.clear('store-dlsite');
      expect(await cache.findCachedProduct(data, 'RJ01014447'), isNull);

      // Re-populate and verify disabled, approval change, corrupt file, and missing secret fail closed.
      await cache.loadOrRefresh(
        data,
        true,
        1,
        run: (_, _) async => {
          'items': [
            {'id': 'RJ01014447', 'title': 'Sample', 'isAdult': false},
          ],
          'more': false,
        },
      );
      expect(await cache.findCachedProduct({...data, 'enabled': false}, 'RJ01014447'), isNull);
      expect(await cache.findCachedProduct({...data, 'approval': 'b' * 64}, 'RJ01014447'), isNull);
      final noKey = StoreCatalogCache(
        secrets: ExtensionSecretStore(root: root),
        standardOnly: true,
      );
      expect(await noKey.findCachedProduct(data, 'RJ01014447'), isNull);

      await secrets.purchasesFile('store-dlsite').writeAsString('{corrupt');
      expect(await cache.findCachedProduct(data, 'RJ01014447'), isNull);

      await secrets.deleteCredential('store-dlsite');
      expect(await cache.findCachedProduct(data, 'RJ01014447'), isNull);
    });

    test('Extensions.readCachedStoreProduct fails closed on disabled or unconfigured stores', () async {
      final temp = testFolder('read-cached-');
      final root = Directory(p.join(temp.path, 'state'));
      final ext = Extensions(
        root: root,
        bundled: sources,
        worker: ExtensionWorker(''),
        secretKey: SecretKey(List.filled(32, 7)),
      );
      expect(await ext.readCachedStoreProduct('bad-id', 'default', '1'), isNull);
      expect(await ext.readCachedStoreProduct('store-dlsite', '-bad', '1'), isNull);
      expect(await ext.readCachedStoreProduct('store-dlsite', 'default', 'RJ123456'), isNull);
    });
  });

  group('Store extension cover URL emission (QuickJS)', () {
    test('store-jast fails closed when variant adult flags or ratings conflict with row', () async {
      final temp = testFolder('jast-rating-');
      final http = FakeTransport();
      final ext = buildExtensions(
        root: Directory(p.join(temp.path, 'state')),
        bundled: sources,
        worker: worker,
        transport: http,
        standardOnly: true,
      );
      await ext.install('bundled', 'store-jast');
      await ext.setCredential('store-jast', 'jast-token');
      http.route = (uri, _) async => jsonEncode({
        'products': [
          {
            'esrbRating': 'T',
            'variant': {
              'gameId': 1,
              'productName': 'Variant Adult Flag',
              'isAdult': true,
              'esrbRating': 'T',
            },
          },
          {
            'esrbRating': 'T',
            'variant': {
              'gameId': 2,
              'productName': 'Variant AO Rating',
              'esrbRating': 'AO',
            },
          },
          {
            'esrbRating': 'T',
            'variant': {
              'gameId': 3,
              'productName': 'Variant eSRB M',
              'eSRBRating': 'M',
            },
          },
          {
            'esrbRating': 'T',
            'variant': {
              'gameId': 4,
              'productName': 'Safe Variant',
              'isAdult': false,
              'esrbRating': 'T',
            },
          },
        ],
        'pages': 1,
      });
      final res = await ext.invoke('store-jast', 'refresh', {});
      final items = (res['items'] as List).cast<Json>();
      expect(items.map((item) => item['id']).toList(), ['4']);
    }, skip: !linux || !bundled);
    test('store-jast supports row.variant schema and legacy flat schema with coverUrl', () async {
      final temp = testFolder('jast-cover-');
      final http = FakeTransport();
      final ext = buildExtensions(
        root: Directory(p.join(temp.path, 'state')),
        bundled: sources,
        worker: worker,
        transport: http,
        standardOnly: false,
      );
      await ext.install('bundled', 'store-jast');
      await ext.setCredential('store-jast', 'jast-token');
      http.route = (uri, _) async => jsonEncode({
        'products': [
          {
            'game': {
              'translations': {
                'en_US': {'id': 11},
              },
            },
            'variant': {
              'gameId': 101,
              'productName': 'Variant VN',
              'imageCdnUrl': 'https://app.jaststore.com/media/image',
              'productImages': {
                'PRODUCT_LIBRARY_CAPSULE': {
                  'path': 'capsule.jpg',
                  'thumbnails': {
                    'tall': '//app.jaststore.com/media/image/tall-capsule.jpg',
                  },
                },
              },
            },
          },
          {
            'id': 202,
            'title': 'Flat VN',
            'esrbRating': 'T',
            'images': [
              {'type': 'PRODUCT_LIBRARY_CAPSULE', 'path': 'flat-cap.jpg'},
            ],
          },
        ],
        'pages': 1,
      });
      final res = await ext.invoke('store-jast', 'refresh', {});
      final items = (res['items'] as List).cast<Json>();
      expect(items, hasLength(2));
      expect(items[0]['id'], '101');
      expect(items[0]['title'], 'Variant VN');
      expect(items[0]['coverUrl'], 'https://app.jaststore.com/media/image/tall-capsule.jpg');
      expect(items[1]['id'], '202');
      expect(items[1]['coverUrl'], 'https://app.jaststore.com/media/image/flat-cap.jpg');
    }, skip: !linux || !bundled);

    test('store-gog normalizes protocol-relative image hashes to _glx_vertical_cover.jpg', () async {
      final temp = testFolder('gog-cover-');
      final http = FakeTransport();
      final ext = buildExtensions(
        root: Directory(p.join(temp.path, 'state')),
        bundled: sources,
        worker: worker,
        transport: http,
        standardOnly: false,
      );
      await ext.install('bundled', 'store-gog');
      await ext.setCredential('store-gog', 'gog-token');
      http.route = (uri, _) async => jsonEncode({
        'page': 1,
        'totalPages': 1,
        'products': [
          {
            'id': 1,
            'title': 'Hash Game',
            'image': '//images.gog-statics.com/abcdef',
            'isAdult': false,
          },
          {
            'id': 2,
            'title': 'Full Ext Game',
            'image': 'https://images.gog-statics.com/xyz.webp',
            'isAdult': false,
          },
        ],
      });
      final res = await ext.invoke('store-gog', 'refresh', {});
      final items = (res['items'] as List).cast<Json>();
      expect(items[0]['coverUrl'], 'https://images.gog-statics.com/abcdef_glx_vertical_cover.jpg');
      expect(items[1]['coverUrl'], 'https://images.gog-statics.com/xyz.webp');
    }, skip: !linux || !bundled);

    test('store-itch emits HTTPS game.cover_url and drops non-HTTPS URLs', () async {
      final temp = testFolder('itch-cover-');
      final http = FakeTransport();
      final ext = buildExtensions(
        root: Directory(p.join(temp.path, 'state')),
        bundled: sources,
        worker: worker,
        transport: http,
        standardOnly: false,
      );
      await ext.install('bundled', 'store-itch');
      await ext.setCredential('store-itch', 'itch-token');
      http.route = (uri, _) async {
        final page = int.parse(uri.queryParameters['page'] ?? '1');
        if (page > 1) return jsonEncode({'page': page, 'owned_keys': const <Object?>[]});
        return jsonEncode({
          'page': 1,
          'owned_keys': [
            {
              'id': 1,
              'game_id': 10,
              'game': {
                'id': 10,
                'title': 'Safe Cover',
                'sensitive': false,
                'cover_url': 'https://img.itch.zone/abc/315x250/x.png',
              },
            },
            {
              'id': 2,
              'game_id': 11,
              'game': {
                'id': 11,
                'title': 'HTTP Cover',
                'sensitive': false,
                'cover_url': 'http://img.itch.zone/bad.png',
              },
            },
          ],
        });
      };
      final res = await ext.invoke('store-itch', 'refresh', {});
      final items = (res['items'] as List).cast<Json>();
      expect(items[0]['coverUrl'], 'https://img.itch.zone/abc/315x250/x.png');
      expect(items[1].containsKey('coverUrl'), isFalse);
    }, skip: !linux || !bundled);
  });
}
