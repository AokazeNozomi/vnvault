import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/stores/steam_depot.dart';

import 'support/extension_fixtures.dart';
import 'support/test_folder.dart';

void main() {
  final worker = extensionWorker();
  final linux = hasNativeWorker(worker);
  final sources = extensionSources();
  final bundled = hasBundledExtensions(sources);
  const id = extensionTestId;
  const host = extensionTestHost;
  const trusted = extensionTestTrustedRepo;
  final digest = extensionTestDigest;
  late Directory temp;
  late FakeTransport http;
  late Extensions registry;
  late Directory root;

  Extensions build(Directory bundle, {bool standardOnly = true}) =>
      buildExtensions(
        root: root,
        bundled: bundle,
        worker: worker,
        transport: http,
        standardOnly: standardOnly,
      );

  setUp(() async {
    temp = testFolder('extension-test-');
    root = Directory(p.join(temp.path, 'state'));
    http = FakeTransport();
    registry = build(temp);
  });

  test('adult entries are unavailable after a policy change', () async {
    await fakeExtensionPackage(temp, isAdult: true);
    await build(temp, standardOnly: false).install('bundled', id);
    expect((await registry.repository('bundled'))['extensions'], isEmpty);
    expect((await registry.catalog())['extensions'], isEmpty);
    await expectLater(registry.invoke(id, 'details', {}), throwsStateError);
    await registry.configure(id, 'remove');
  });

  test(
    'review binds both script bytes and manifest permissions before fetching',
    () async {
      await fakeExtensionPackage(temp);
      var scriptReads = 0;
      http.route = (uri, _) async {
        if (uri.path.endsWith('.js')) scriptReads++;
        return File(p.join(temp.path, uri.path.substring(1))).readAsString();
      };
      Future<Json> review() async =>
          ((await registry.repository(trusted))['extensions'] as List<Json>)
              .single;
      final reviewed = await review();
      Future<void> approve(Json row) => registry.install(
        trusted,
        id,
        expectedDigest: row['sha256'] as String,
        expectedApproval: row['approval'] as String,
      );
      final index = File(p.join(temp.path, 'index.json'));
      final original = jsonDecode(await index.readAsString()) as Json;
      final manifest = (original['extensions'] as List<dynamic>).single as Json;
      manifest['authHost'] = null;
      manifest['approval'] = reviewed['approval'];
      await index.writeAsString(jsonEncode(original));
      await expectLater(approve(reviewed), throwsStateError);
      expect(scriptReads, 0);
      final current = await review();
      expect(current['sha256'], reviewed['sha256']);
      expect(current['approval'], isNot(reviewed['approval']));
      await approve(current);
      expect(scriptReads, 1);
      await fakeExtensionPackage(temp, script: '()=>({different:true})');
      await expectLater(approve(current), throwsStateError);
      expect(scriptReads, 1);
      final retained =
          ((await registry.catalog())['extensions'] as List<Json>).single;
      expect(retained['approval'], current['approval']);
    },
  );

  test(
    'stale configuration cannot change or remove replacement package data',
    () async {
      await fakeExtensionPackage(temp);
      await registry.install('bundled', id);
      Future<Json> entry() async =>
          ((await registry.catalog())['extensions'] as List<Json>).single;
      final old = (await entry())['approval'] as String;
      final oldRevision = (await entry())['revision'] as String;
      await registry.configure(
        id,
        'remove',
        expectedApproval: old,
        expectedRevision: oldRevision,
      );
      http.route = (uri, _) =>
          File(p.join(temp.path, uri.path.substring(1))).readAsString();
      await registry.install(trusted, id);
      final current = (await entry())['approval'] as String;
      await registry.setCredential(
        id,
        'new-value',
        expectedApproval: current,
        expectedRevision: (await entry())['revision'] as String,
      );
      final cache = await File(p.join(root.path, '$id.purchases'))
          .writeAsString('new cache');
      final secret = File(p.join(root.path, '$id.secret'));
      final encrypted = await secret.readAsBytes();
      for (final action in ['disable', 'enable', 'remove']) {
        if (action == 'enable') {
          await registry.configure(
            id,
            'disable',
            expectedApproval: current,
            expectedRevision: (await entry())['revision'] as String,
          );
        }
        final before = await entry();
        await expectLater(
          registry.configure(
            id,
            action,
            expectedApproval: old,
            expectedRevision: oldRevision,
          ),
          throwsStateError,
        );
        expect(await entry(), before);
        expect(await secret.readAsBytes(), encrypted);
        expect(await cache.readAsString(), 'new cache');
      }
      await registry.configure(
        id,
        'enable',
        expectedApproval: current,
        expectedRevision: (await entry())['revision'] as String,
      );
      expect((await entry())['enabled'], isTrue);
      await registry.configure(
        id,
        'remove',
        expectedApproval: current,
        expectedRevision: (await entry())['revision'] as String,
      );
      expect((await registry.catalog())['extensions'], isEmpty);
      expect(await secret.exists(), isFalse);
      expect(await cache.exists(), isFalse);
    },
  );

  test(
    'stale reviews cannot save or clear a replacement extension credential',
    () async {
      await fakeExtensionPackage(temp);
      await registry.install('bundled', id);
      Future<String> approval() async =>
          ((await registry.catalog())['extensions'] as List<Json>)
                  .single['approval']
              as String;
      final old = await approval();
      Future<String> revision() async =>
          ((await registry.catalog())['extensions'] as List<Json>)
                  .single['revision']
              as String;
      final oldRevision = await revision();
      await registry.configure(id, 'remove');
      http.route = (uri, _) =>
          File(p.join(temp.path, uri.path.substring(1))).readAsString();
      await registry.install(trusted, id);
      final current = await approval();
      expect(current, isNot(old));
      final secret = File(p.join(root.path, '$id.secret'));
      await expectLater(
        registry.setCredential(
          id,
          'old-value',
          expectedApproval: old,
          expectedRevision: oldRevision,
        ),
        throwsStateError,
      );
      expect(await secret.exists(), isFalse);
      await registry.setCredential(
        id,
        'new-value',
        expectedApproval: current,
        expectedRevision: await revision(),
      );
      final encrypted = await secret.readAsBytes();
      for (final input in ['', 'stale-value']) {
        await expectLater(
          registry.setCredential(
            id,
            input,
            expectedApproval: old,
            expectedRevision: oldRevision,
          ),
          throwsStateError,
        );
        expect(await secret.readAsBytes(), encrypted);
      }
      await registry.setCredential(
        id,
        '',
        expectedApproval: current,
        expectedRevision: await revision(),
      );
      expect(await secret.exists(), isFalse);
    },
  );

  test('review revisions distinguish identical installs, credentials and old dialogs', () async {
    await fakeExtensionPackage(temp);
    final item =
        ((await registry.repository('bundled'))['extensions'] as List<Json>)
            .single;
    final approval = item['approval'] as String;
    Future<String> revision() async {
      final installed =
          ((await registry.catalog())['extensions'] as List<Json>).single;
      expect(installed['approval'], approval);
      expect(installed.containsKey('generation'), isFalse);
      return installed['revision'] as String;
    }

    Future<void> install(String? reviewed) => registry.install(
      'bundled',
      id,
      expectedDigest: item['sha256'] as String,
      expectedApproval: approval,
      expectedRevision: reviewed,
    );
    Future<void> change(String action, String reviewed) => registry.configure(
      id,
      action,
      expectedApproval: approval,
      expectedRevision: reviewed,
    );
    Future<void> credential(String value, String reviewed) =>
        registry.setCredential(
          id,
          value,
          expectedApproval: approval,
          expectedRevision: reviewed,
        );
    await install(null);
    final original = await revision();
    expect(await revision(), original);
    await expectLater(install(null), throwsStateError);
    await expectLater(
      registry.configure(id, 'remove', expectedApproval: approval),
      throwsStateError,
    );
    await expectLater(
      registry.setCredential(id, 'secret', expectedApproval: approval),
      throwsStateError,
    );
    await change('remove', original);
    await expectLater(install(original), throwsStateError);
    await install(null);
    final replacement = await revision();
    expect(replacement, isNot(original));
    await expectLater(change('remove', original), throwsStateError);
    await expectLater(credential('old', original), throwsStateError);

    // Both administrators saw the same initial row. Only the first update wins.
    final saving = credential('same-value', replacement);
    await expectLater(change('remove', replacement), throwsStateError);
    await saving;
    final connected = await revision();
    await expectLater(credential('stale', replacement), throwsStateError);
    await expectLater(change('remove', replacement), throwsStateError);
    await credential('same-value', connected);
    final renewed = await revision();
    expect(renewed, isNot(connected));
    final secret = File(p.join(root.path, '$id.secret'));
    final encrypted = await secret.readAsBytes();
    await expectLater(credential('', connected), throwsStateError);
    await expectLater(install(connected), throwsStateError);
    await expectLater(change('disable', connected), throwsStateError);
    expect(await secret.readAsBytes(), encrypted);
    await install(renewed);
    expect(await secret.readAsBytes(), encrypted);
    await expectLater(change('remove', renewed), throwsStateError);
    await credential('', await revision());
    await expectLater(credential('old', replacement), throwsStateError);
    expect(await secret.exists(), isFalse);
    final empty = await revision();
    await credential('once', empty);
    await credential('', await revision());
    expect(await revision(), isNot(empty));
    await expectLater(change('remove', empty), throwsStateError);
    final beforeToggle = await revision();
    await change('disable', beforeToggle);
    await change('enable', await revision());
    await expectLater(change('remove', beforeToggle), throwsStateError);
  });

  test('update respects disabled state, repository ownership and credential removal', () async {
    await fakeExtensionPackage(temp);
    await registry.install('bundled', id);
    await registry.configure(id, 'disable');
    await registry.setCredential(id, 'private-value');
    final secret = File(p.join(root.path, '$id.secret'));
    expect(await secret.readAsString(), isNot(contains('private-value')));
    await registry.install('bundled', id);
    final catalog = await registry.catalog();
    final entry = (catalog['extensions'] as List<dynamic>).single as Json;
    expect(entry['enabled'], isFalse);
    expect(entry['configured'], isTrue);
    expect(entry.containsKey('source'), isFalse);
    http.route = (uri, _) =>
        File(p.join(temp.path, uri.path.substring(1))).readAsString();
    await expectLater(registry.install(trusted, id), throwsStateError);
    await expectLater(registry.invoke(id, 'details', {}), throwsStateError);
    await registry.configure(id, 'remove');
    expect(await secret.exists(), isFalse);
  });

  test('index covers packaged sources with exact matching digests', () async {
    final manager = build(sources, standardOnly: false);
    final indexFile = File(p.join(sources.path, 'index.json'));
    final rawIndex = await indexFile.readAsString();
    expect(rawIndex, isNot(contains('\r')));
    final rows =
        (await manager.repository('bundled'))['extensions'] as List<Json>;
    expect(rows, hasLength(10));
    final ids = rows.map((e) => e['id']).toSet();
    expect(
      ids,
      containsAll([
        'metadata-vndb',
        'metadata-bangumi',
        'metadata-dlsite',
        'metadata-erogamescape',
        'metadata-steamgriddb',
        'store-steam',
        'store-itch',
        'store-gog',
        'store-dlsite',
        'store-jast',
      ]),
    );
    for (final row in rows) {
      final source = await File(
        p.join(sources.path, 'sources', '${row['id']}.js'),
      ).readAsString();
      expect(source, isNot(contains('\r')));
      expect(sha256.convert(utf8.encode(source)).toString(), row['sha256']);
      await manager.install('bundled', row['id'] as String);
    }
    expect((await manager.catalog())['extensions'], hasLength(rows.length));
  }, skip: !bundled);

  group('native QuickJS', () {
    test('ErogameScape validates offline records before replacing a private import', () async {
      const provider = 'metadata-erogamescape';
      final manager = build(sources, standardOnly: false);
      final standard = build(sources);
      expect(
        jsonEncode(await standard.repository('bundled')),
        isNot(contains(provider)),
      );
      await manager.install('bundled', provider);
      final entries = [
        for (var id = 1; id <= 26; id++)
          {
            'id': id,
            'gamename': 'Example $id',
            'furigana': 'カナ',
            'brandname': 'Studio',
            'sellday': '2020-02-29',
            'median': 85,
            'count2': 12,
          },
      ];
      await manager.setCredential(provider, jsonEncode(entries));
      final secret = File(p.join(root.path, '$provider.secret'));
      expect(await secret.readAsString(), isNot(contains('Example')));
      final search = await manager.invoke(provider, 'search', {
        'query': 'カナ',
        'page': 2,
      });
      expect(search['more'], isFalse);
      expect(search['items'], hasLength(1));
      for (final bad in [
        {'id': 0},
        {'id': '../etc'},
        {'url': 'https://example.org'},
        {'gamename': 'A\u0000B'},
        {'median': 101},
        {'count2': -1},
        {'sellday': '2024-02-31'},
        {
          'brandname': ['unexpected'],
        },
      ]) {
        await expectLater(
          manager.setCredential(
            provider,
            jsonEncode([
              {...entries.first, ...bad},
            ]),
          ),
          throwsStateError,
        );
      }
      await expectLater(
        manager.setCredential(
          provider,
          jsonEncode([
            entries.first,
            {...entries.first, 'id': '1'},
          ]),
        ),
        throwsStateError,
      );
      final details = await manager.invoke(provider, 'details', {
        'id': '1',
        'records': <Json>[],
        'standardOnly': true,
      });
      expect(details['original'], 'Example 1');
      expect(details['rating'], 85);
      expect(details['votes'], 12);
      expect(details['developers'], [
        {'name': 'Studio'},
      ]);
      expect(details['available'], isTrue);
      final missing = await manager.invoke(provider, 'details', {'id': '99'});
      expect(missing['available'], isFalse);
      await expectLater(
        standard.invoke(provider, 'details', {'id': '1'}),
        throwsStateError,
      );
      await manager.setCredential(provider, '');
      expect(await secret.exists(), isFalse);
      await expectLater(
        manager.invoke(provider, 'details', {'id': '1', 'records': entries}),
        throwsStateError,
      );
      expect(http.requested, isNull);
    }, skip: !linux || !bundled);

    test(
      'SteamGridDB requires a token and keeps untagged art hidden',
      () async {
        final manager = build(sources);
        const provider = 'metadata-steamgriddb';
        await manager.install('bundled', provider);
        await expectLater(
          manager.invoke(provider, 'details', {'id': '9'}),
          throwsStateError,
        );
        expect(http.requested, isNull);
        await manager.setCredential(provider, 'art-token');
        http.route = (uri, _) async {
          expect(uri.host, 'www.steamgriddb.com');
          expect(http.auth, 'Bearer art-token');
          expect(uri.queryParameters['nsfw'], 'false');
          if (uri.path == '/api/v2/heroes/game/9') {
            return jsonEncode({
              'data': [
                {'nsfw': false, 'url': 'hero-allowed', 'thumb': 'hero-thumb'},
              ],
            });
          }
          expect(uri.path, '/api/v2/grids/game/9');
          if (uri.queryParameters['dimensions'] == '600x900') {
            return jsonEncode({'data': <Object>[]});
          }
          return jsonEncode({
            'data': [
              {'nsfw': true, 'url': 'blocked'},
              {'nsfw': false, 'untagged': true, 'url': 'unknown'},
              {'nsfw': false, 'url': 'allowed'},
            ],
          });
        };
        final details = await manager.invoke(provider, 'details', {'id': '9'});
        expect(details['artwork'], hasLength(1));
        expect((details['image'] as Json)['url'], 'allowed');
        expect(details['heroes'], hasLength(1));
        expect((details['hero'] as Json)['url'], 'hero-allowed');
      },
      skip: !linux || !bundled,
    );

    test('Steam caches the full library once, filters descriptors, verifies ownership and storefront, and blocks API key leaks', () async {
      const store = 'store-steam';
      final fakeBin = await File(p.join(temp.path, 'steam-bin'))
          .writeAsString('#!/bin/sh\n');
      final fakeDepot = SteamDepotDownloader(
        executable: fakeBin.path,
        environment: {'PATH': '/usr/bin'},
        startProcess:
            (
              exec,
              args, {
              required environment,
              required includeParentEnvironment,
            }) async {
              final outDir = args[args.indexOf('-dir') + 1];
              await File(p.join(outDir, 'vn.exe')).writeAsString('MZ');
              return FakeProcess(<int>[], exitCodeValue: 0);
            },
      );
      final manager = Extensions(
        root: await Directory(p.join(temp.path, 'ext-steam')).create(),
        bundled: sources,
        worker: worker,
        secretKey: SecretKey(List.filled(32, 7)),
        transport: http,
        steamDepot: fakeDepot,
      );
      await manager.install('bundled', store);
      await manager.setCredential(store, '76561198000000001:testkey');
      final legacyEntry =
          ((await manager.catalog())['extensions'] as List<Json>).single;
      expect(legacyEntry['steamDepotAvailable'], isTrue);
      expect(legacyEntry['canMirror'], isFalse);

      await manager.setCredential(
        store,
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'testkey',
          'username': 'steam_reader',
          'os': 'windows',
        }),
      );
      final depotEntry =
          ((await manager.catalog())['extensions'] as List<Json>).single;
      expect(depotEntry['steamDepotAvailable'], isTrue);
      expect(depotEntry['canMirror'], isTrue);

      var reads = 0;
      var appDetailsResponse = jsonEncode({
        '1': {
          'success': true,
          'data': {
            'content_descriptors': {
              'ids': [2, 5],
            },
          },
        },
      });
      http.route = (uri, _) async {
        reads++;
        if (uri.host == 'store.steampowered.com') {
          expect(http.auth, isNull);
          expect(uri.queryParameters['appids'], anyOf('1', '2'));
          expect(uri.queryParameters.containsKey('filters'), isFalse);
          return appDetailsResponse;
        }
        expect(uri.host, 'api.steampowered.com');
        expect(uri.toString(), isNot(contains('testkey')));
        expect(http.auth, 'Steam testkey');
        if (uri.queryParameters.containsKey('input_json')) {
          final filter = jsonDecode(uri.queryParameters['input_json']!) as Json;
          expect(filter['steamid'], '76561198000000001');
          final requested = (filter['appids_filter'] as List).single as int;
          return jsonEncode({
            'response': {
              'game_count': 1,
              'games': [
                {'appid': requested, 'name': 'Game $requested'},
              ],
            },
          });
        }
        expect(uri.queryParameters['steamid'], '76561198000000001');
        return jsonEncode({
          'response': {
            'game_count': 218,
            'games': [
              for (var i = 1; i <= 215; i++)
                {
                  'appid': i,
                  'name': 'Game $i',
                  if (i == 2) 'content_descriptorids': [2, 5],
                },
              {
                'appid': 216,
                'name': 'Adult 1',
                'content_descriptorids': [1],
              },
              {
                'appid': 217,
                'name': 'Adult 3',
                'content_descriptorids': [3],
              },
              {
                'appid': 218,
                'name': 'Adult 4',
                'content_descriptorids': [4],
              },
            ],
          },
        });
      };
      final first = await manager.invoke(store, 'refresh', {});
      expect(first['more'], isTrue);
      expect(
        (first['items'] as List<dynamic>).cast<Json>().every(
          (r) => r['isAdult'] == false && r['canDownload'] != false,
        ),
        isTrue,
      );
      final last = await manager.invoke(store, 'cached', {'page': 3});
      expect(last['items'], hasLength(15));
      expect(last['more'], isFalse);
      expect(last['snapshot'], first['snapshot']);
      expect(reads, 1);

      // Clean app passes both GetOwnedGames input_json and Storefront check.
      final staged = await manager.download(
        store,
        '1',
        await Directory(p.join(temp.path, 'steam-stage')).create(),
        snapshot: first['snapshot'] as String,
      );
      expect(await staged.exists(), isTrue);

      // Storefront descriptor 1 blocks download with typed contentDenied.
      appDetailsResponse = jsonEncode({
        '1': {
          'success': true,
          'data': {
            'content_descriptors': {
              'ids': [1],
            },
          },
        },
      });
      await expectLater(
        manager.download(
          store,
          '1',
          await Directory(p.join(temp.path, 'steam-deny-1')).create(),
          snapshot: first['snapshot'] as String,
        ),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.contentDenied,
          ),
        ),
      );

      // Unverified / failed Storefront response fails closed.
      appDetailsResponse = jsonEncode({
        '1': {'success': false},
      });
      await expectLater(
        manager.download(
          store,
          '1',
          await Directory(p.join(temp.path, 'steam-deny-2')).create(),
          snapshot: first['snapshot'] as String,
        ),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.contentDenied,
          ),
        ),
      );

      // Rejects JSON depot credential on stale v1.2.0 manifest.
      final extFile = File(p.join(temp.path, 'ext-steam', '$store.json'));
      final saved = jsonDecode(await extFile.readAsString()) as Json;
      saved['version'] = '1.2.0';
      await extFile.writeAsString(jsonEncode(saved));
      await expectLater(
        manager.setCredential(
          store,
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'testkey',
            'username': 'steam_reader',
          }),
        ),
        throwsStateError,
      );

      // Rejects privateAppIds on stale v1.3.0 manifest.
      saved['version'] = '1.3.0';
      await extFile.writeAsString(jsonEncode(saved));
      await expectLater(
        manager.setCredential(
          store,
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'testkey',
            'username': 'steam_reader',
            'privateAppIds': ['123456'],
          }),
        ),
        throwsStateError,
      );

      // Restore 1.4.0 and verify failed refresh preserves old snapshot.
      saved['version'] = '1.4.0';
      await extFile.writeAsString(jsonEncode(saved));
      http.route = (_, _) async => '{"response":{"game_count":2,"games":[]}}';
      await expectLater(manager.invoke(store, 'refresh', {}), throwsStateError);
      // Steam's private-profile response omits game_count and games; must fail
      // closed when privateAppIds is empty instead of committing a 0-game cache.
      http.route = (_, _) async => '{"response":{}}';
      await expectLater(manager.invoke(store, 'refresh', {}), throwsStateError);
      expect(
        (await manager.invoke(store, 'cached', {}))['snapshot'],
        first['snapshot'],
      );

      // Unrestricted policy allows adult descriptors through sync/download.
      final unrestricted = Extensions(
        root: await Directory(p.join(temp.path, 'ext-steam-all')).create(),
        bundled: sources,
        worker: worker,
        secretKey: SecretKey(List.filled(32, 7)),
        transport: http,
        steamDepot: fakeDepot,
        standardOnly: false,
      );
      await unrestricted.install('bundled', store);
      await unrestricted.setCredential(
        store,
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'testkey',
          'username': 'steam_reader',
        }),
      );
      http.route = (uri, _) async {
        if (uri.host == 'store.steampowered.com') {
          fail('Unrestricted download should not require storefront check');
        }
        if (uri.queryParameters.containsKey('input_json')) {
          return jsonEncode({
            'response': {
              'game_count': 1,
              'games': [
                {
                  'appid': 217,
                  'name': 'Adult 3',
                  'content_descriptorids': [3],
                },
              ],
            },
          });
        }
        return jsonEncode({
          'response': {
            'game_count': 1,
            'games': [
              {
                'appid': 217,
                'name': 'Adult 3',
                'content_descriptorids': [3],
              },
            ],
          },
        });
      };
      final all = await unrestricted.invoke(store, 'refresh', {});
      expect((all['items'] as List<Json>).single['isAdult'], isTrue);
      final adultStage = await unrestricted.download(
        store,
        '217',
        await Directory(p.join(temp.path, 'steam-adult-stage')).create(),
        snapshot: all['snapshot'] as String,
      );
      expect(await adultStage.exists(), isTrue);
    }, skip: !linux || !bundled);

    test('itch.io owns keys across short and duplicate pages and rechecks an upload', () async {
      const store = 'store-itch';
      final manager = build(sources);
      await manager.install('bundled', store);
      await manager.setCredential(
        store,
        jsonEncode({
          'token': 'private-token',
          'purchases': [
            approvedPurchase('1', direct: true),
            approvedPurchase('7', adult: true),
            approvedPurchase('9'),
          ],
        }),
      );
      final account =
          ((await manager.catalog())['extensions'] as List<Json>).single;
      expect(account['canMirror'], isTrue);
      expect(account['canListUploads'], isTrue);
      var owns = true;
      var permitted = true;
      Json key(int game) => {
        'game': {'id': game, 'title': 'Title $game'},
        'game_id': game,
        'id': 445566 + game,
      };
      final calls = <String>[];
      http.route = (uri, _) async {
        expect(http.auth, 'Bearer private-token');
        expect(uri.host, 'api.itch.io');
        calls.add(uri.path);
        if (uri.path == '/games/1/uploads') {
          expect(uri.queryParameters['download_key_id'], '445567');
          return jsonEncode({
            'uploads': [
              if (permitted) {'id': 234, 'filename': 'book.zip', 'size': 3},
              {'id': 456, 'demo': true},
              {'id': 789, 'game_id': 2},
            ],
          });
        }
        expect(uri.path, '/profile/owned-keys');
        if (uri.queryParameters['game_ids'] != null) {
          expect(uri.queryParameters['game_ids'], '1');
          return jsonEncode({
            'owned_keys': [if (owns) key(1)],
          });
        }
        final page = int.parse(uri.queryParameters['page']!);
        return jsonEncode({
          'page': page,
          'owned_keys': switch (page) {
            1 || 2 => [key(1)],
            3 => [key(2), key(7)],
            _ => <Json>[],
          },
        });
      };
      final snapshot = await manager.invoke(store, 'refresh', {});
      expect(calls, hasLength(4));
      final products = (snapshot['items'] as List<dynamic>).cast<Json>();
      expect(products.map((row) => row['id']), ['1', '2']);
      expect(products.map((row) => row['canDownload']), [true, false]);
      expect(jsonEncode(snapshot), isNot(contains('private-token')));
      expect(jsonEncode(snapshot), isNot(contains('445567')));
      expect(jsonEncode(snapshot), isNot(contains('hidden')));
      final uploads = await manager.invoke(store, 'uploads', {'id': '1'});
      expect(uploads['items'], [
        {'id': '234', 'title': 'book.zip', 'size': 3, 'canDownload': false},
      ]);
      Future<File> download(String id) => manager.download(
        store,
        id,
        temp,
        snapshot: snapshot['snapshot'] as String,
      );
      calls.clear();
      for (final id in ['2', '7', '9']) {
        await expectLater(download(id), throwsStateError);
      }
      expect(calls, isEmpty);
      owns = false;
      await expectLater(download('1'), throwsStateError);
      owns = true;
      permitted = false;
      await expectLater(download('1'), throwsStateError);
      expect(http.resolved, isNull);
      permitted = true;
      http.signedUrl = 'https://unapproved.example.org/file';
      await expectLater(download('1'), throwsFormatException);
      http.signedUrl = 'https://$host/approved?signature=ephemeral';
      final file = await download('1');
      expect(p.basename(file.path), digest);
      expect(http.resolveAuthorization, 'Bearer private-token');
      expect(
        http.resolved.toString(),
        'https://api.itch.io/uploads/234/download?download_key_id=445567',
      );
      expect(http.requested.toString(), http.signedUrl);
      expect(http.auth, isNull);
      await manager.setCredential(store, '');
      await expectLater(download('1'), throwsStateError);
    }, skip: !linux || !bundled);

    test(
      'GOG rechecks the reviewed page before a linked file transfer',
      () async {
        const store = 'store-gog';
        final manager = build(sources);
        await manager.install('bundled', store);
        await manager.setCredential(
          store,
          jsonEncode({
            'token': 'private',
            'purchases': [approvedPurchase('2')],
          }),
        );
        var removed = false;
        http.route = (uri, _) async {
          expect(http.auth, 'Bearer private');
          final page = int.parse(uri.queryParameters['page']!);
          return jsonEncode({
            'totalPages': 2,
            'products': [
              if (!removed) {'id': page, 'title': 'Owned $page'},
            ],
          });
        };
        final catalog = await manager.invoke(store, 'refresh', {});
        Future<File> download() => manager.download(
          store,
          '2',
          temp,
          snapshot: catalog['snapshot'] as String,
        );
        removed = true;
        await expectLater(download(), throwsStateError);
        expect(http.requested?.queryParameters['page'], '2');
        removed = false;
        await download();
        expect(http.requested?.host, host);
        expect(http.auth, isNull);
      },
      skip: !linux || !bundled,
    );

    test('unrated live GOG items are catalog-only under standardOnly and export cannot downgrade adult API flags', () async {
      const store = 'store-gog';
      final standard = build(sources, standardOnly: true);
      await standard.install('bundled', store);
      await standard.setCredential(
        store,
        jsonEncode({'token': 'private', 'purchases': <Json>[]}),
      );
      http.route = (uri, _) async {
        if (uri.path.startsWith('/account/gameDetails/')) {
          return jsonEncode({
            'downloads': [
              {
                'windows': [
                  {'manualUrl': '/downloads/game/installer'},
                ],
              },
            ],
          });
        }
        return jsonEncode({
          'totalPages': 1,
          'page': 1,
          'products': [
            {'id': 2, 'title': 'Unrated GOG'},
          ],
        });
      };
      final stdCat = await standard.invoke(store, 'refresh', {});
      final stdItem = (stdCat['items'] as List<dynamic>).cast<Json>().single;
      expect(stdItem['isAdult'], isNull);
      expect(stdItem['canDownload'], isFalse);
      await expectLater(
        standard.download(
          store,
          '2',
          temp,
          snapshot: stdCat['snapshot'] as String,
        ),
        throwsStateError,
      );

      // Under standardOnly: false, unrated live GOG item is downloadable.
      final unrestricted = build(sources, standardOnly: false);
      http.signedUrl = 'https://$host/gog-installer';
      final openCat = await unrestricted.invoke(store, 'refresh', {});
      final openItem = (openCat['items'] as List<dynamic>).cast<Json>().single;
      expect(openItem['canDownload'], isTrue);
      await unrestricted.download(
        store,
        '2',
        temp,
        snapshot: openCat['snapshot'] as String,
      );
      expect(http.requested?.host, host);

      // Export entry with isAdult: false must not downgrade API isAdult: true.
      await unrestricted.setCredential(
        store,
        jsonEncode({
          'token': 'private',
          'purchases': [approvedPurchase('2', adult: false)],
        }),
      );
      http.route = (uri, _) async => jsonEncode({
        'totalPages': 1,
        'page': 1,
        'products': [
          {'id': 2, 'title': 'Flagged GOG', 'isAdult': true},
        ],
      });
      final flaggedCat = await unrestricted.invoke(store, 'refresh', {});
      final flagged = (flaggedCat['items'] as List<dynamic>)
          .cast<Json>()
          .single;
      expect(flagged['isAdult'], isTrue);
    }, skip: !linux || !bundled);

    test(
      'all supported purchase exports sync, redact and replace stale entries',
      () async {
        final manager = build(sources, standardOnly: false);
        for (final store in [
          'store-gog',
          'store-itch',
          'store-jast',
          'store-dlsite',
        ]) {
          await manager.install('bundled', store);
          final export = jsonEncode([approvedPurchase('123')]);
          await manager.setCredential(store, export);
          final first = await manager.invoke(store, 'refresh', {});
          final second = await manager.invoke(store, 'refresh', {});
          expect(first['items'], second['items']);
          expect(second['items'], hasLength(1));
          expect(jsonEncode(second), isNot(contains('hidden')));
          await expectLater(
            manager.download(
              store,
              '123',
              temp,
              snapshot: first['snapshot'] as String,
            ),
            throwsStateError,
          );
          await manager.download(
            store,
            '123',
            temp,
            snapshot: second['snapshot'] as String,
          );
          expect(http.auth, isNull);
          await manager.setCredential(store, '[]');
          expect(
            (await manager.invoke(store, 'refresh', {}))['items'],
            isEmpty,
          );
          await manager.configure(store, 'remove');
          expect((await manager.catalog())['extensions'], isEmpty);
        }
      },
      skip: !linux || !bundled,
    );

    Future<Json> eval(String script) => worker.invoke(
      script: script,
      operation: 'test',
      input: {},
      fetch: (_, _) async => 'test',
      configured: false,
    );

    test('no process, filesystem or module access, only the four bounded operations', () async {
      final result = await eval('''(api)=>{
        api.emitBatch([]);
        return {result: api.html('<a href="x">ok</a>','a')[0],
          configured:api.secrets(), types:[typeof process,typeof require,typeof std,typeof os]};
      }''');
      expect(result['result'], {'text': 'ok', 'href': 'x'});
      expect(result['types'], everyElement('undefined'));
      expect(result['configured'], false);
      expect(result['items'], isEmpty);
      await expectLater(
        eval("()=>bridge(['filesystem'])"),
        throwsFormatException,
      );
      await expectLater(eval('api=>api.emitBatch([1])'), throwsFormatException);
    });
    test('worker enforces CPU, memory, call and batch limits', () async {
      await expectLater(eval('()=>{while(true){}}'), throwsStateError);
      await expectLater(
        eval('()=>({x:new ArrayBuffer(90000000)})'),
        throwsStateError,
      );
      await expectLater(
        eval('api=>{for(let i=0;i<130;i++)api.secrets();return {}}'),
        throwsFormatException,
      );
      await expectLater(
        eval('api=>api.emitBatch(Array(5001).fill({}))'),
        throwsFormatException,
      );
    });

    test(
      'only the designated host sees a token, secret is unavailable to script',
      () async {
        await fakeExtensionPackage(
          temp,
          script:
              "(api,op,input)=>({available:api.secrets(),text:api.http(input.url)})",
        );
        await registry.install('bundled', id);
        await registry.setCredential(id, 'secret');
        // Restore a pre-revision installation without touching its credential.
        final file = File(p.join(root.path, '$id.json'));
        final legacy = jsonDecode(await file.readAsString()) as Json;
        legacy.remove('generation');
        await file.writeAsString(jsonEncode(legacy));
        final row =
            ((await registry.catalog())['extensions'] as List<Json>).single;
        await registry.install(
          'bundled',
          id,
          expectedDigest: row['sha256'] as String,
          expectedApproval: row['approval'] as String,
          expectedRevision: row['revision'] as String,
        );
        final data = await registry.invoke(id, 'test', {
          'url': 'https://$host/ok',
        });
        expect(data, {'available': true, 'text': 'hello'});
        expect(http.auth, 'Bearer secret');
        await expectLater(
          registry.invoke(id, 'test', {'url': 'https://other.org/'}),
          throwsFormatException,
        );
        expect(http.requested?.path, '/ok');
      },
    );

    test(
      'purchase exports are redacted, checked and restricted to owned items',
      () async {
        final manager = build(sources);
        const store = 'store-jast';
        await manager.install('bundled', store);
        final hash = sha256.convert([1, 2, 3]).toString();
        await manager.setCredential(
          store,
          jsonEncode([
            for (final number in [0, 1])
              {
                'id': '$number',
                'title': 'Book $number',
                'url': 'https://$host/file?signed=secret',
                'sha256': hash,
                'isAdult': number == 1,
              },
          ]),
        );
        final result = await manager.invoke(store, 'sync', {});
        expect(result['items'], [
          {'id': '0', 'title': 'Book 0', 'isAdult': false},
        ]);
        expect(jsonEncode(result), isNot(contains('secret')));
        await manager.syncConfigured();
        final snapshot = await manager.invoke(store, 'cached', {});
        expect(snapshot['items'], result['items']);
        final cache = File(p.join(root.path, '$store.purchases'));
        expect(await cache.readAsString(), isNot(contains('Book 0')));
        await manager.configure(store, 'disable');
        await expectLater(
          manager.invoke(store, 'cached', {}),
          throwsStateError,
        );
        await manager.configure(store, 'enable');
        Future<File> download(String key) => manager.download(
          store,
          key,
          temp,
          snapshot: snapshot['snapshot'] as String,
        );
        await expectLater(download('1'), throwsStateError);
        await expectLater(download('missing'), throwsStateError);
        final file = await download('0');
        expect(p.basename(file.path), hash);
        expect(http.requested?.path, '/file');
        expect(http.auth, isNull);
        await manager.setCredential(
          store,
          jsonEncode([
            {
              'id': '0',
              'title': 'Replacement',
              'url': 'https://$host/replacement',
              'sha256': hash,
              'isAdult': false,
            },
          ]),
        );
        await expectLater(download('0'), throwsStateError);
        final replacement = await manager.invoke(store, 'refresh', {});
        expect(replacement['snapshot'], isNot(snapshot['snapshot']));
        await expectLater(download('0'), throwsStateError);
        expect(http.requested?.path, '/file');
        await manager.download(
          store,
          '0',
          temp,
          snapshot: replacement['snapshot'] as String,
        );
        expect(http.requested?.path, '/replacement');
        await manager.setCredential(store, '');
        expect(await cache.exists(), isFalse);
        await expectLater(
          manager.invoke(store, 'cached', {}),
          throwsStateError,
        );
      },
      skip: !linux || !bundled,
    );

    test(
      'DLsite distinguishes unavailable legacy IDs from provider failures',
      () async {
        final manager = build(sources, standardOnly: false);
        const provider = 'metadata-dlsite';
        await manager.install('bundled', provider);
        Future<Json> details(String id) =>
            manager.invoke(provider, 'details', {'id': id});
        http.route = (uri, body) async {
          expect(uri.host, 'www.dlsite.com');
          expect(uri.path, '/home/api/=/product.json');
          expect(body, isNull);
          final code = uri.queryParameters['workno'];
          if (code == 'VJ002737') return '[]';
          if (code == 'VJ002738') return '{}';
          if (code == 'VJ002739') {
            return '[{"workno":"VJ00002739","work_name":"Other"}]';
          }
          return jsonEncode([
            {
              'workno': code,
              'work_name': 'Example',
              'age_category_string': 'general',
              'site_id': code == 'VJ003594' ? 'pro' : '../unexpected',
            },
          ]);
        };
        for (final code in ['VJ002737', 'VJ002739']) {
          expect(await details(code), {
            'id': code,
            'available': false,
            'reason': 'unavailable',
          });
        }
        await expectLater(details('VJ002738'), throwsStateError);
        for (final code in ['VJ003594', 'RJ01520493']) {
          final record = await details(' ${code.toLowerCase()} ');
          expect(record['available'], isTrue);
          expect(record['id'], code);
          final site = code.startsWith('VJ') ? 'pro' : 'home';
          expect(record['links'], [
            {
              'label': 'DLsite',
              'url':
                  'https://www.dlsite.com/$site/work/=/product_id/$code.html',
            },
          ]);
        }
      },
      skip: !linux || !bundled,
    );

    test(
      'VNDB filters each artwork, trait, role and release independently',
      () async {
        final manager = build(sources);
        const provider = 'metadata-vndb';
        await manager.install('bundled', provider);
        const safeArt = {
          'url': 'safe',
          'sexual': 0,
          'violence': 0,
          'votecount': 2,
        };
        const unknown = {
          'url': 'unknown',
          'sexual': 0,
          'violence': 0,
          'votecount': 0,
        };
        http.route = (uri, body) async {
          expect(uri.host, 'api.vndb.org');
          final request = jsonDecode(body!) as Json;
          expect(request['filters'], contains('='));
          final rows = switch (uri.path) {
            '/kana/vn' => [
              {
                'id': 'v17',
                'title': 'Sample',
                'titles': [
                  {
                    'lang': 'ja',
                    'title': 'サンプル',
                    'latin': 'Sanpuru',
                    'official': true,
                  },
                ],
                'image': unknown,
                'screenshots': [
                  safeArt,
                  {...safeArt, 'sexual': 1},
                  {...safeArt, 'violence': 1},
                  unknown,
                ],
                'tags': [
                  {'category': 'cont', 'spoiler': 0},
                  {'category': 'ero', 'spoiler': 0},
                  {'category': 'cont', 'spoiler': 2},
                ],
                'va': [
                  {
                    'staff': {'id': 's2'},
                    'character': {'id': 'c0'},
                  },
                ],
              },
            ],
            '/kana/character' => [
              for (final n in [0, 1, 2])
                {
                  'id': 'c$n',
                  'vns': [
                    {'id': 'v17', 'spoiler': n, 'role': 'main'},
                  ],
                  'traits': [
                    {'spoiler': 1},
                    {'spoiler': 0},
                  ],
                  'image': unknown,
                },
            ],
            '/kana/release' => [
              {
                'id': 'r1',
                'has_ero': false,
                'minage': 12,
                'languages': [
                  {'lang': 'ja'},
                ],
                'producers': [
                  {'id': 'p1', 'name': 'Publisher', 'publisher': true},
                ],
              },
              {
                'id': 'r2',
                'has_ero': true,
                'minage': 18,
                'languages': [
                  {'lang': 'en'},
                ],
                'producers': [
                  {'id': 'p2', 'name': 'Hidden', 'publisher': true},
                ],
              },
            ],
            _ => throw StateError('Unexpected endpoint'),
          };
          return jsonEncode({'results': rows, 'more': false});
        };
        final details = await manager.invoke(provider, 'details', {
          'id': 'v17',
          'standardOnly': false,
        });
        expect(details['image'], isNull);
        expect(details['screenshots'], [safeArt]);
        expect(details['tags'], hasLength(1));
        expect(details['releases'], hasLength(1));
        expect(details['languages'], ['ja']);
        expect(details['original'], 'サンプル');
        expect(details['romaji'], 'Sanpuru');
        expect(details['aliases'], ['Sanpuru']);
        expect(details['publishers'], [
          {'id': 'p1', 'name': 'Publisher'},
        ]);
        final character =
            (details['characters'] as List<dynamic>).single as Json;
        expect(character['image'], isNull);
        expect(character['traits'], [
          {'spoiler': 0},
        ]);
        expect(character['voices'], [
          {'id': 's2'},
        ]);
      },
      skip: !linux || !bundled,
    );

    test(
      'public VNDB queries, roles and compressed dictionaries',
      () async {
        final manager = Extensions(
          root: root,
          bundled: sources,
          worker: worker,
        );
        const provider = 'metadata-vndb';
        await manager.install('bundled', provider);
        final details = await manager.invoke(provider, 'details', {
          'id': 'v17',
        });
        expect(details['id'], 'v17');
        expect(details['characters'], isNotEmpty);
        expect(details['releases'], isNotEmpty);
        for (final operation in ['tags', 'traits']) {
          final data = await manager.invoke(provider, operation, {});
          final rows = (data['items'] as List<dynamic>).cast<Json>();
          expect(rows.length, greaterThan(100));
          expect(rows.every((row) => row['isAdult'] == false), isTrue);
        }
      },
      skip:
          !linux ||
          !bundled ||
          Platform.environment['VNVAULT_TEST_VNDB'] != '1',
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('store-steam 1.4.0 surfaces hidden games, handles empty library, paginates 18 privateAppIds, and fails closed under standard_only', () async {
      const store = 'store-steam';
      final fakeBin = await File(p.join(temp.path, 'steam-priv-bin'))
          .writeAsString('#!/bin/sh\n');
      final depotDir = await Directory(p.join(temp.path, 'steam-priv-data'))
          .create();
      final usedDataDirs = <String?>[];
      final fakeDepot = SteamDepotDownloader(
        executable: fakeBin.path,
        dataDirectory: depotDir.path,
        environment: {'PATH': '/usr/bin'},
        startProcess:
            (
              exec,
              args, {
              required environment,
              required includeParentEnvironment,
            }) async {
              usedDataDirs.add(environment['HOME']);
              final outDir = args[args.indexOf('-dir') + 1];
              await File(p.join(outDir, 'vn.exe')).writeAsString('MZ');
              return FakeProcess(<int>[], exitCodeValue: 0);
            },
      );
      final privateIds = [for (var i = 1; i <= 18; i++) '${5000 + i}'];
      final standard = Extensions(
        root: await Directory(p.join(temp.path, 'ext-steam-priv')).create(),
        bundled: sources,
        worker: worker,
        secretKey: SecretKey(List.filled(32, 9)),
        transport: http,
        steamDepot: fakeDepot,
      );
      await standard.install('bundled', store);
      await standard.setCredential(
        store,
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'secretA',
          'username': 'reader_a',
          'privateAppIds': privateIds,
        }),
      );
      await standard.setCredential(
        store,
        jsonEncode({
          'steamId': '76561198000000002',
          'apiKey': 'secretB',
          'username': 'reader_b',
          'privateAppIds': ['9999'],
        }),
        accountId: 'jp',
        label: 'JP Alt',
      );

      final seenOwnedUrls = <String>[];
      http.route = (uri, _) async {
        if (uri.host == 'api.steampowered.com') {
          seenOwnedUrls.add(uri.toString());
          if (uri.queryParameters.containsKey('input_json')) {
            return jsonEncode({'response': <String, Object>{}});
          }
          // Empty library with omitted `games` array.
          return jsonEncode({
            'response': {'game_count': 0},
          });
        }
        final id = uri.queryParameters['appids']!;
        if (id == '5002') {
          return jsonEncode({
            id: {
              'success': true,
              'data': {
                'name': 'Adult Private',
                'content_descriptors': {
                  'ids': [3],
                },
              },
            },
          });
        }
        if (id == '5003') {
          return jsonEncode({
            id: {'success': false},
          });
        }
        return jsonEncode({
          id: {
            'success': true,
            'data': {
              'name': 'Private Game $id',
              'content_descriptors': {
                'ids': [2],
              },
            },
          },
        });
      };

      final synced = await standard.invoke(store, 'refresh', {});
      expect(
        seenOwnedUrls.where((url) => !url.contains('input_json')),
        hasLength(1),
      );
      expect(
        seenOwnedUrls.any(
          (url) =>
              url.contains('include_played_free_games=1') &&
              url.contains('skip_unvetted_apps=0'),
        ),
        isTrue,
      );
      final rows = (synced['items'] as List<dynamic>).cast<Json>();
      // 18 private IDs minus adult (5002) and unverified (5003).
      expect(rows, hasLength(16));
      expect(rows.any((r) => r['id'] == '5002'), isFalse);
      expect(rows.any((r) => r['id'] == '5003'), isFalse);
      expect(
        rows.firstWhere((r) => r['id'] == '5018')['title'],
        'Private Game 5018',
      );

      // Download private app missing from GetOwnedGames succeeds when listed
      // and uses the account-isolated Steam directory.
      await standard.download(
        store,
        '5001',
        await Directory(p.join(temp.path, 'priv-stage-1')).create(),
        snapshot: synced['snapshot'] as String,
      );
      expect(usedDataDirs.last, depotDir.path);

      final jpSync = await standard.invoke(
        store,
        'refresh',
        {},
        accountId: 'jp',
      );
      await standard.download(
        store,
        '9999',
        await Directory(p.join(temp.path, 'priv-stage-2')).create(),
        accountId: 'jp',
        snapshot: jpSync['snapshot'] as String,
      );
      expect(usedDataDirs.last, p.join(depotDir.path, 'accounts', 'jp'));

      // Unrestricted keeps delisted private apps as `Steam App <id>`.
      final unrestricted = Extensions(
        root: await Directory(p.join(temp.path, 'ext-steam-priv-all')).create(),
        bundled: sources,
        worker: worker,
        secretKey: SecretKey(List.filled(32, 9)),
        transport: http,
        steamDepot: fakeDepot,
        standardOnly: false,
      );
      await unrestricted.install('bundled', store);
      await unrestricted.setCredential(
        store,
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'secretA',
          'username': 'reader_a',
          'privateAppIds': ['5003'],
        }),
      );
      final all = await unrestricted.invoke(store, 'refresh', {});
      final delisted = (all['items'] as List<dynamic>).cast<Json>().single;
      expect(delisted['id'], '5003');
      expect(delisted['title'], 'Steam App 5003');
      expect(delisted['isAdult'], isTrue);
    }, skip: !linux || !bundled);
  }, skip: !linux);
}
