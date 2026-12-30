import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/admin/inbox.dart';
import 'package:vnvault_server/src/admin/promoter.dart';
import 'package:vnvault_server/src/extensions/domain/manifest.dart';
import 'package:vnvault_server/src/extensions/domain/steam_credential.dart';
import 'package:vnvault_server/src/extensions/domain/store_credential.dart';
import 'package:vnvault_server/src/extensions/domain/store_policy.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/extension_locks.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/extensions/storage/account_registry.dart';
import 'package:vnvault_server/src/extensions/storage/secret_store.dart';
import 'package:vnvault_server/src/extensions/storage/store_catalog_cache.dart';
import 'package:vnvault_server/src/extensions/stores/steam_depot.dart';
import 'package:vnvault_server/src/extensions/stores/store_download_resolver.dart';

import 'support/extension_fixtures.dart';
import 'support/test_folder.dart';

void main() {
  test(
    'HTML bridge accepts only single selectors and bounds returned text',
    () async {
      for (final selector in ['a', '.ref', '#item']) {
        final rows = await queryHtml(
          '<a class="ref" id="item" href="x">Title</a>',
          selector,
        );
        expect(rows.single, {'text': 'Title', 'href': 'x'});
      }
      for (final selector in ['a b', 'div a', '#item.ref', '*', 'a,b']) {
        await expectLater(queryHtml('<a/>', selector), throwsFormatException);
      }
      await expectLater(
        queryHtml('<div><div>${'x' * 150000}</div></div>', 'div'),
        throwsFormatException,
      );
      final manyLinks = [
        for (var i = 0; i < 250; i++) '<a href="/nav/$i">Nav $i</a>',
        '<a href="/dl/target">Game</a>',
      ].join();
      final parsed = await queryHtml(manyLinks, 'a');
      expect(parsed, hasLength(251));
      expect(parsed.last, {'text': 'Game', 'href': '/dl/target'});
      final tooMany = List.filled(
        maxHtmlResults + 1,
        '<a href="x">y</a>',
      ).join();
      await expectLater(queryHtml(tooMany, 'a'), throwsFormatException);
    },
  );

  test(
    'BundledStorePolicy reports live-session canMirror, DLsite worker and Steam honesty',
    () {
      expect(
        BundledStorePolicy.all.keys,
        unorderedEquals([
          'store-itch',
          'store-gog',
          'store-jast',
          'store-dlsite',
          'store-steam',
        ]),
      );
      for (final id in ['store-itch', 'store-gog', 'store-jast']) {
        final policy = BundledStorePolicy.all[id]!;
        final data = <String, dynamic>{
          'id': id,
          'kind': 'store',
          'repository': 'bundled',
          'authHost': 'store.example.org',
          'hosts': ['store.example.org'],
        };
        final live = BundledStorePolicy.parseAccount(data, 'session-token', {
          'cdn.example.org',
        });
        expect(
          policy.canMirrorFor(
            standardOnly: true,
            hasSteamDepot: false,
            credential: live,
          ),
          isTrue,
          reason: '$id live session',
        );
        expect(
          () => BundledStorePolicy.parseAccount(
            data,
            jsonEncode({'cookie': 'sid=abc'}),
            {'cdn.example.org'},
          ),
          throwsFormatException,
        );
      }
      final dlsite = BundledStorePolicy.all['store-dlsite']!;
      final dlsiteLogin = BundledStorePolicy.parseAccount(
        {
          'id': 'store-dlsite',
          'kind': 'store',
          'repository': 'bundled',
          'authHost': 'www.dlsite.com',
          'hosts': ['www.dlsite.com', 'play.dlsite.com'],
        },
        jsonEncode({
          'type': 'dlsite_login',
          'loginId': 'user@example.com',
          'password': 'secret',
        }),
        {'cdn.example.org'},
      );
      expect(
        dlsite.canMirrorFor(
          standardOnly: true,
          hasSteamDepot: false,
          hasDlsiteWorker: false,
          credential: dlsiteLogin,
        ),
        isFalse,
      );
      expect(
        dlsite.canMirrorFor(
          standardOnly: true,
          hasSteamDepot: false,
          hasDlsiteWorker: true,
          credential: dlsiteLogin,
        ),
        isTrue,
      );
      final steam = BundledStorePolicy.all['store-steam']!;
      expect(
        steam.canMirrorFor(standardOnly: true, hasSteamDepot: false),
        isFalse,
      );
      expect(
        steam.canMirrorFor(standardOnly: true, hasSteamDepot: true),
        isFalse,
      );
      expect(
        steam.canMirrorFor(
          standardOnly: true,
          hasSteamDepot: true,
          hasSteamUsername: true,
        ),
        isTrue,
      );
    },
  );

  test('StoreCatalogCache allows empty adult-filtered pages for DLsite, JAST and GOG', () async {
    final extTemp = testFolder('vnv-cache-policy-');
    final secretKey = SecretKey(List<int>.generate(32, (i) => i));
    final secrets = ExtensionSecretStore(root: extTemp, secretKey: secretKey);
    final cache = StoreCatalogCache(secrets: secrets, standardOnly: true);

    for (final storeId in ['store-dlsite', 'store-jast', 'store-gog']) {
      final data = <String, dynamic>{
        'id': storeId,
        'kind': 'store',
        'repository': 'bundled',
        'authHost': 'store.example.org',
        'hosts': ['store.example.org'],
        'enabled': true,
        'approval': 'a' * 64,
      };
      await secrets.writeCredential(data, 'token-value');
      final result = await cache.loadOrRefresh(
        data,
        true,
        1,
        run: (op, input) async {
          expect(op, 'sync');
          if (input['page'] == 1) {
            return {'items': <Json>[], 'more': true};
          }
          return {
            'items': [
              {'id': '1', 'title': 'Safe Title', 'isAdult': false},
            ],
            'more': false,
          };
        },
      );
      expect(result['items'], [
        {'id': '1', 'title': 'Safe Title', 'isAdult': false},
      ]);
      // Non-int page rejects cleanly with StateError (not TypeError).
      await expectLater(
        cache.loadOrRefresh(data, false, 'bad', run: (_, _) async => {}),
        throwsStateError,
      );
    }

    // Other stores still fail closed on empty non-final pages.
    final other = <String, dynamic>{
      'id': 'store-itch',
      'kind': 'store',
      'repository': 'bundled',
      'authHost': 'api.itch.io',
      'hosts': ['api.itch.io'],
      'enabled': true,
      'approval': 'b' * 64,
    };
    await secrets.writeCredential(other, 'token-value');
    await expectLater(
      cache.loadOrRefresh(
        other,
        true,
        1,
        run: (_, _) async => {'items': <Json>[], 'more': true},
      ),
      throwsStateError,
    );
  });

  final worker = extensionWorker();
  final linux = hasNativeWorker(worker);
  final sources = extensionSources();
  final bundled = hasBundledExtensions(sources);
  const id = extensionTestId;
  const host = extensionTestHost;
  const trusted = extensionTestTrustedRepo;
  final digest = extensionTestDigest;
  late Directory temp;
  late Directory root;
  late FakeTransport http;
  late Extensions registry;

  Extensions build(Directory bundle, {bool standardOnly = true}) =>
      buildExtensions(
        root: root,
        bundled: bundle,
        worker: worker,
        transport: http,
        standardOnly: standardOnly,
      );

  setUp(() async {
    temp = testFolder('extension-security-');
    root = Directory(p.join(temp.path, 'state'));
    http = FakeTransport();
    registry = build(temp);
  });

  test(
    'startup validates key lengths without exposing malformed credentials',
    () {
      const name = 'EXTENSION_SECRET_KEY';
      expect(Extensions.fromEnvironment({}).secretKey, isNull);
      expect(
        Extensions.fromEnvironment({
          name: base64Encode(List<int>.filled(32, 1)),
        }).secretKey,
        isNotNull,
      );
      for (final input in [
        {name: 'Sensitive!invalid-base64'},
        {name: base64Encode(List<int>.filled(31, 3))},
        {name: base64Encode(List<int>.filled(33, 4))},
        {
          'EXTENSION_REPOSITORIES':
              'https://user:secret@plugins.example.org/index.json',
        },
        {
          'EXTENSION_REPOSITORIES':
              'https://plugins.example.org/index.json?token=sensitive',
        },
      ]) {
        expect(
          () => Extensions.fromEnvironment(input),
          throwsA(
            isA<FormatException>()
                .having((e) => e.source, 'source', isNull)
                .having(
                  (e) => e.toString(),
                  'log output',
                  isNot(contains(input.values.single)),
                ),
          ),
        );
      }
    },
  );

  test('only HTTPS allowlisted names and public addresses qualify', () {
    for (final address in [
      '127.0.0.1',
      '0.0.0.0',
      '10.0.1.2',
      '100.64.20.1',
      '192.168.1.2',
      '169.254.169.254',
      '::1',
      '::ffff:127.0.0.1',
      'fe80::1',
      'fd00::1',
      '2002:7f00:1::',
    ]) {
      expect(
        ProviderTransport.publicAddress(InternetAddress(address)),
        isFalse,
        reason: address,
      );
    }
    for (final address in ['1.1.1.1', '2606:4700:4700::1111']) {
      expect(ProviderTransport.publicAddress(InternetAddress(address)), isTrue);
    }
    for (final url in [
      'http://$host',
      'https://bad.$host',
      'https://$host:444',
      'https://user@$host',
      'https://$host/path#bad',
      'https://127.0.0.1',
    ]) {
      expect(
        () => validateAllowedHttpsOrigin(Uri.parse(url), {host, '127.0.0.1'}),
        throwsFormatException,
      );
    }
    validateAllowedHttpsOrigin(Uri.parse('https://$host/path'), {host});
    expect(
      Extensions.fromEnvironment({'EXTENSION_HOSTS': 'CDN.Example.COM,  Api.Test'}).allowedHosts,
      {'cdn.example.com', 'api.test'},
    );
  });

  test('invalid digest, path traversal and untrusted repositories fail before installation', () async {
    final source = await fakeExtensionPackage(temp);
    await source.writeAsString('tamper');
    await expectLater(registry.install('bundled', id), throwsStateError);
    await expectLater(
      registry.install('bundled', '../test'),
      throwsFormatException,
    );
    await expectLater(
      registry.install('https://other.org/index.json', id),
      throwsStateError,
    );
    expect(http.requested, isNull);
    expect((await registry.catalog())['extensions'], isEmpty);
  });

  test('gzip dumps are bounded after decompression', () async {
    final text = 'x' * 16000;
    Stream<List<int>> decode(int limit) => ProviderTransport.inflateDump(
      Stream.value(gzip.encode(utf8.encode(text))),
      limit,
    );
    expect(await decode(16000).transform(utf8.decoder).join(), text);
    await expectLater(decode(15999).drain<void>(), throwsStateError);
  });

  test(
    'linked account credentials have a single reviewed file per ID',
    () async {
      final manager = build(sources);
      for (final store in ['store-gog', 'store-itch']) {
        await manager.install('bundled', store);
        for (final bad in [
          [approvedPurchase('1'), approvedPurchase('1')],
          [
            {...approvedPurchase('1'), 'sha256': 'bad'},
          ],
          [
            {...approvedPurchase('1'), 'title': ''},
          ],
          [
            {
              ...approvedPurchase('1'),
              'url': 'https://unknown.example.org/game',
            },
          ],
          [approvedPurchase('1', direct: true)],
          {
            'token': 'leaked secret',
            'purchases': [approvedPurchase('1')],
          },
          {
            'token': 'hidden',
            'purchases': [approvedPurchase('not-numeric')],
          },
          {
            'token': 'hidden',
            'purchases': [
              {...approvedPurchase('1'), 'uploadId': '4'},
            ],
          },
          if (store == 'store-gog')
            {
              'token': 'hidden',
              'purchases': [approvedPurchase('1', direct: true)],
            },
        ]) {
          await expectLater(
            manager.setCredential(store, jsonEncode(bad)),
            throwsA(
              isA<FormatException>()
                  .having((e) => e.source, 'source', isNull)
                  .having(
                    (e) => e.toString(),
                    'message',
                    isNot(contains('hidden')),
                  ),
            ),
          );
        }
        await manager.setCredential(store, 'hidden');
        final catalog = jsonEncode(await manager.catalog());
        expect(catalog, isNot(contains('hidden')));
        expect(catalog, contains('"canMirror":true'));
      }
    },
    skip: !bundled,
  );

  test(
    'StoreAccount rejects cookie envelopes and supports typed auth credentials',
    () {
      const storeData = <String, dynamic>{
        'id': 'store-dlsite',
        'kind': 'store',
        'repository': 'bundled',
        'authHost': 'www.dlsite.com',
        'hosts': ['www.dlsite.com', 'play.dlsite.com'],
      };
      for (final bad in [
        {'cookie': ''},
        {'cookie': 'sid=abc'},
        {'cookie': 'sid=bad\r\nX-Injected: 1'},
        {'cookie': 'sid=ok', 'token': 'ambiguous'},
        <String, dynamic>{},
      ]) {
        expect(
          () => BundledStorePolicy.parseAccount(storeData, jsonEncode(bad), {host}),
          throwsA(
            isA<FormatException>()
                .having((e) => e.source, 'source', isNull)
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(contains('X-Injected')),
                )
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(contains('ambiguous')),
                ),
          ),
        );
      }

      final itchOAuth = BundledStorePolicy.parseAccount(
        {
          'id': 'store-itch',
          'kind': 'store',
          'repository': 'bundled',
          'authHost': 'api.itch.io',
          'hosts': ['api.itch.io'],
        },
        jsonEncode({'type': 'itch_oauth', 'accessToken': 'itch-oauth-tok'}),
        {host},
      );
      expect(itchOAuth, isA<ItchOAuthCredential>());
      expect(itchOAuth.authType, 'oauth');
      expect(
        BundledStorePolicy.all['store-itch']!.canListUploadsFor(
          {'version': '1.2.0'},
          itchOAuth,
        ),
        isTrue,
      );

      final gogOAuth = BundledStorePolicy.parseAccount(
        {
          'id': 'store-gog',
          'kind': 'store',
          'repository': 'bundled',
          'authHost': 'www.gog.com',
          'hosts': ['www.gog.com'],
        },
        jsonEncode({'type': 'gog_oauth', 'refreshToken': 'gog-rt'}),
        {host},
      );
      expect(gogOAuth, isA<GogOAuthCredential>());
      expect(gogOAuth.accountHint, isNull);

      final jastLogin = BundledStorePolicy.parseAccount(
        {
          'id': 'store-jast',
          'kind': 'store',
          'repository': 'bundled',
          'authHost': 'app.jaststore.com',
          'hosts': ['app.jaststore.com'],
        },
        jsonEncode({
          'type': 'jast_login',
          'email': 'player@example.com',
          'password': 'secret',
        }),
        {host},
      );
      expect(jastLogin, isA<JastLoginCredential>());
      expect(jastLogin.accountHint, 'player@example.com');

      // Existing Steam, VNDB, and default Bearer headers stay intact.
      expect(
        authorizationHeaderFor(
          {
            'id': 'store-steam',
            'kind': 'store',
            'repository': 'bundled',
            'authHost': 'api.steampowered.com',
          },
          Uri.https('api.steampowered.com', '/test'),
          '76561198000000001:mykey',
        ),
        'Steam mykey',
      );
      expect(
        authorizationHeaderFor(
          {
            'id': 'store-steam',
            'kind': 'store',
            'repository': 'bundled',
            'authHost': 'api.steampowered.com',
          },
          Uri.https('api.steampowered.com', '/test'),
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'jsonkey123',
            'username': 'steam_user',
            'os': 'windows',
          }),
        ),
        'Steam jsonkey123',
      );
      expect(
        authorizationHeaderFor(
          {
            'id': 'store-steam',
            'kind': 'store',
            'repository': 'bundled',
            'authHost': 'api.steampowered.com',
          },
          Uri.https('store.steampowered.com', '/api/appdetails'),
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'jsonkey123',
            'username': 'steam_user',
          }),
        ),
        isNull,
      );
      expect(
        authorizationHeaderFor(
          {
            'id': 'metadata-vndb',
            'kind': 'metadata',
            'repository': 'bundled',
            'authHost': 'api.vndb.org',
          },
          Uri.https('api.vndb.org', '/kana/vn'),
          'vndb-token',
        ),
        'Token vndb-token',
      );
      expect(
        authorizationHeaderFor(
          {
            'id': 'store-jast',
            'kind': 'store',
            'repository': 'bundled',
            'authHost': 'app.jaststore.com',
          },
          Uri.https(
            'app.jaststore.com',
            '/api/v2/shop/account/user-games',
          ),
          'jast-token',
        ),
        'Bearer jast-token',
      );
      expect(
        authorizationHeaderFor(
          {
            'id': 'store-jast',
            'kind': 'store',
            'repository': 'bundled',
            'authHost': 'app.jaststore.com',
          },
          Uri.https(host, '/cdn/file'),
          'jast-token',
        ),
        isNull,
      );
    },
  );

  test(
    'SteamCredential parses legacy and JSON formats and rejects unsafe fields',
    () {
      final legacy = SteamCredential.parse('76561198000000001:abc123XYZ');
      expect(legacy.steamId, '76561198000000001');
      expect(legacy.apiKey, 'abc123XYZ');
      expect(legacy.username, isNull);
      expect(legacy.operatingSystem, 'windows');
      expect(legacy.canDownloadDepot, isFalse);

      final full = SteamCredential.parse(
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'abc123XYZ',
          'username': 'vn_reader.01',
          'os': 'linux',
        }),
      );
      expect(full.username, 'vn_reader.01');
      expect(full.operatingSystem, 'linux');
      expect(full.canDownloadDepot, isTrue);

      expect(SteamCredential.tryParseApiKey('76561198000000001:key9'), 'key9');
      expect(SteamCredential.tryParseApiKey('invalid'), isNull);

      for (final bad in [
        '7656119800000000:abc123',
        '76561198000000001:',
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'abc123',
          'username': '-app',
        }),
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'abc123',
          'password': 'secret',
        }),
        jsonEncode({
          'steamId': '76561198000000001',
          'apiKey': 'abc123',
          'os': 'freebsd',
        }),
        jsonEncode({'steamId': '76561198000000001', 'apiKey': 'a' * 4096}),
      ]) {
        expect(
          () => SteamCredential.parse(bad),
          throwsFormatException,
          reason: bad,
        );
      }
    },
  );

  test('SteamDepotDownloader uses remember-password CLI, prepares dataDir, packages STORE ZIPs for promotion, and classifies failures', () async {
    expect(
      SteamDepotDownloader.fromEnvironment(const <String, String>{}),
      isNull,
    );
    expect(
      SteamDepotDownloader.fromEnvironment({'DEPOT_DOWNLOADER_BIN': ''}),
      isNull,
    );
    await expectLater(
      SteamDepotDownloader.validateExecutable('relative/DepotDownloader'),
      throwsStateError,
    );
    await expectLater(
      SteamDepotDownloader.validateExecutable(p.join(temp.path, 'missing-bin')),
      throwsStateError,
    );
    for (final badId in ['', '0', '-1', '../123', '12a', '12345678901']) {
      expect(
        () => SteamDepotDownloader.buildArguments(
          appId: badId,
          outputDirectory: temp.path,
          username: 'steamuser',
        ),
        throwsFormatException,
      );
    }
    expect(
      () => SteamDepotDownloader.buildArguments(
        appId: '220',
        outputDirectory: temp.path,
        username: '-badflag',
      ),
      throwsFormatException,
    );
    expect(
      () => SteamDepotDownloader.buildArguments(
        appId: '220',
        outputDirectory: temp.path,
        username: 'steamuser',
        operatingSystem: 'solaris',
      ),
      throwsFormatException,
    );
    await expectLater(
      SteamDepotDownloader.prepareDataDirectory('relative/steam'),
      throwsStateError,
    );
    final dataFile = await File(p.join(temp.path, 'not-a-dir'))
        .writeAsString('x');
    await expectLater(
      SteamDepotDownloader.prepareDataDirectory(dataFile.path),
      throwsStateError,
    );
    final dataDirPath = p.join(temp.path, 'steam-data');
    final scrubbed = SteamDepotDownloader.scrubbedEnvironment({
      'PATH': '/usr/bin',
      'LANG': 'C.UTF-8',
      'HOME': '/tmp/home',
      'TMPDIR': '/tmp/scratch',
      'EXTENSION_SECRET_KEY': 'must-not-leak',
      'AWS_SECRET_ACCESS_KEY': 'must-not-leak',
    }, dataDirPath);
    expect(scrubbed, {
      'PATH': '/usr/bin',
      'LANG': 'C.UTF-8',
      'HOME': dataDirPath,
      'TMPDIR': '/tmp/scratch',
      'XDG_DATA_HOME': dataDirPath,
      'XDG_CONFIG_HOME': dataDirPath,
      'DOTNET_BUNDLE_EXTRACT_BASE_DIR': '/tmp/scratch',
    });

    expect(
      SteamDepotDownloader.classifyFailure(
        'Please enter account password or approve Steam Guard',
      ),
      DownloadFailureReason.steamSessionRequired,
    );
    expect(
      SteamDepotDownloader.classifyFailure(
        'System.ArgumentException: LogOn requires a username and password or access token to be set in \'details\'.',
      ),
      DownloadFailureReason.steamSessionRequired,
    );
    expect(
      SteamDepotDownloader.classifyFailure(
        'Error: App 220 is not available from this account.',
      ),
      DownloadFailureReason.steamAppUnavailable,
    );
    expect(
      SteamDepotDownloader.classifyFailure('unexpected network error'),
      DownloadFailureReason.failed,
    );
    expect(
      SteamDepotDownloader.classifyFailure('promotional offer expired'),
      DownloadFailureReason.failed,
    );
    for (final phrase in [
      'Steam Guard required',
      'expired session detected',
      'refresh token expired',
      'login expired',
      'missing access token',
    ]) {
      expect(
        SteamDepotDownloader.classifyFailure(phrase),
        DownloadFailureReason.steamSessionRequired,
        reason: phrase,
      );
    }

    final fakeBin = await File(p.join(temp.path, 'fake-depot'))
        .writeAsString('#!/bin/sh\n');
    final stage = await Directory(p.join(temp.path, 'stage')).create();
    final library = await Directory(p.join(temp.path, 'library')).create();
    final inbox = StoreInbox(stage, library);
    List<String>? seenArgs;
    Map<String, String>? seenEnv;
    bool? seenIncludeParent;
    final stdinBytes = <int>[];
    final payload = utf8.encode('depot-contents');

    final downloader = SteamDepotDownloader(
      executable: fakeBin.path,
      dataDirectory: dataDirPath,
      environment: {
        'PATH': '/usr/bin',
        'TMPDIR': '/tmp/scratch',
        'SECRET_ENV': 'should-be-dropped',
      },
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async {
            seenArgs = args;
            seenEnv = environment;
            seenIncludeParent = includeParentEnvironment;
            final outDir = args[args.indexOf('-dir') + 1];
            await Directory(p.join(outDir, '.DepotDownloader')).create();
            await File(p.join(outDir, '.DepotDownloader', 'config'))
                .writeAsString('internal');
            await Directory(p.join(outDir, 'savedata')).create();
            await File(p.join(outDir, 'savedata', 'slot1.sav'))
                .writeAsString('save');
            await File(p.join(outDir, '.DS_Store')).writeAsString('junk');
            await File(p.join(outDir, 'game.log')).writeAsString('log');
            final nested = await Directory(p.join(outDir, 'Game (1)', 'sub'))
                .create(recursive: true);
            await File(p.join(nested.path, 'data%1.bin')).writeAsBytes(payload);
            return FakeProcess(stdinBytes, exitCodeValue: 0);
          },
    );

    final jobId = '1' * 32;
    final receipt = await inbox.stage(
      jobId,
      () => false,
      (tempStage) => downloader.download(
        appId: '220',
        username: 'steamuser',
        operatingSystem: 'windows',
        stage: tempStage,
      ),
    );
    expect(await Directory(dataDirPath).exists(), isTrue);
    expect(seenIncludeParent, isFalse);
    expect(seenEnv, {
      'PATH': '/usr/bin',
      'TMPDIR': '/tmp/scratch',
      'HOME': dataDirPath,
      'XDG_DATA_HOME': dataDirPath,
      'XDG_CONFIG_HOME': dataDirPath,
      'DOTNET_BUNDLE_EXTRACT_BASE_DIR': '/tmp/scratch',
    });
    expect(seenArgs, isNotNull);
    expect(seenArgs!.take(2), ['-app', '220']);
    expect(seenArgs!.skip(4), [
      '-os',
      'windows',
      '-username',
      'steamuser',
      '-remember-password',
    ]);
    expect(stdinBytes, isEmpty);

    // Confirm the single-file STORE ZIP promotes cleanly through StoreInbox
    // with excluded files stripped and special portable names intact.
    final inboxRows =
        (await inbox.list(1))['items']! as List<Map<String, Object>>;
    final promoted = await inbox.promote(
      jobId,
      receipt.digest,
      inboxRows.single['stamp']! as String,
      target: const GamePromotionTarget('SteamGame'),
    );
    expect(promoted.destination, 'managed/SteamGame');
    expect(promoted.files, 1);
    expect(
      await File(
        p.join(library.path, 'managed', 'SteamGame', 'sub', 'data%1.bin'),
      ).readAsBytes(),
      payload,
    );

    // Verify classified failure on non-zero exit and full cleanup.
    final failing = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async => FakeProcess(
            <int>[],
            exitCodeValue: 1,
            stderrText: 'Steam Guard code required',
          ),
    );
    final stageFail = await Directory(p.join(temp.path, 'stage-fail')).create();
    await expectLater(
      failing.download(appId: '220', username: 'steamuser', stage: stageFail),
      throwsA(
        isA<DownloadFailureException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailureReason.steamSessionRequired,
        ),
      ),
    );
    expect(await stageFail.list().toList(), isEmpty);

    // Verify responsive cancellation kills a running process and cleans up.
    late FakeProcess runningProc;
    var cancelNow = false;
    final cancelling = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async {
            runningProc = FakeProcess(<int>[]);
            return runningProc;
          },
    );
    final stageCancel = await Directory(p.join(temp.path, 'stage-cancel'))
        .create();
    final cancelTimer = Timer(
      const Duration(milliseconds: 50),
      () => cancelNow = true,
    );
    try {
      await expectLater(
        cancelling.download(
          appId: '220',
          username: 'steamuser',
          stage: stageCancel,
          cancelled: () => cancelNow,
          timeout: const Duration(hours: 4),
        ),
        throwsStateError,
      );
    } finally {
      cancelTimer.cancel();
    }
    expect(runningProc.killed, isTrue);
    expect(await stageCancel.list().toList(), isEmpty);

    // Verify maxFiles and maxBytes limits reject oversized depot output.
    final tooMany = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      maxFiles: 1,
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async {
            final outDir = args[args.indexOf('-dir') + 1];
            await File(p.join(outDir, 'a.bin')).writeAsString('a');
            await File(p.join(outDir, 'b.bin')).writeAsString('b');
            return FakeProcess(<int>[], exitCodeValue: 0);
          },
    );
    final stageFiles = await Directory(p.join(temp.path, 'stage-files'))
        .create();
    await expectLater(
      tooMany.download(appId: '220', username: 'steamuser', stage: stageFiles),
      throwsA(
        isA<DownloadFailureException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailureReason.quotaExceeded,
        ),
      ),
    );
    expect(await stageFiles.list().toList(), isEmpty);

    final tooBig = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      maxBytes: 4,
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async {
            final outDir = args[args.indexOf('-dir') + 1];
            await File(p.join(outDir, 'big.bin')).writeAsString('12345');
            return FakeProcess(<int>[], exitCodeValue: 0);
          },
    );
    final stageBig = await Directory(p.join(temp.path, 'stage-big')).create();
    await expectLater(
      tooBig.download(appId: '220', username: 'steamuser', stage: stageBig),
      throwsA(
        isA<DownloadFailureException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailureReason.quotaExceeded,
        ),
      ),
    );
    expect(await stageBig.list().toList(), isEmpty);

    // Verify live watcher kills a running process that writes past maxBytes.
    late FakeProcess runawayProc;
    final liveLimit = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      maxBytes: 4,
      startProcess:
          (
            exec,
            args, {
            required environment,
            required includeParentEnvironment,
          }) async {
            final outDir = args[args.indexOf('-dir') + 1];
            await File(p.join(outDir, 'runaway.bin')).writeAsString('123456');
            runawayProc = FakeProcess(<int>[]);
            return runawayProc;
          },
    );
    final stageLive = await Directory(p.join(temp.path, 'stage-live')).create();
    await expectLater(
      liveLimit.download(appId: '220', username: 'steamuser', stage: stageLive),
      throwsA(
        isA<DownloadFailureException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailureReason.quotaExceeded,
        ),
      ),
    );
    expect(runawayProc.killed, isTrue);
    expect(await stageLive.list().toList(), isEmpty);
  });

  test('SteamDepotDownloader parses percent lines and emits downloading, packing, and verifying progress', () async {
    expect(SteamDepotDownloader.parseProgressPercent(' 42.50% downloading'), closeTo(0.425, 0.0001));
    expect(SteamDepotDownloader.parseProgressPercent('100% done'), 1.0);
    expect(SteamDepotDownloader.parseProgressPercent('no percent here'), isNull);

    final temp = testFolder('vnv-steam-prog-');
    final fakeBin = File(p.join(temp.path, 'DepotDownloader'))
      ..writeAsStringSync('#!/bin/sh\n');
    final stage = await Directory(p.join(temp.path, 'stage')).create();
    final events = <DownloadProgress>[];
    final downloader = SteamDepotDownloader(
      executable: fakeBin.path,
      environment: {'PATH': '/usr/bin'},
      startProcess: (exec, args, {required environment, required includeParentEnvironment}) async {
        final outDir = args[args.indexOf('-dir') + 1];
        await File(p.join(outDir, 'game.bin')).writeAsBytes(List.filled(64, 7));
        return FakeProcess(
          <int>[],
          exitCodeValue: 0,
          stdoutText: ' 25.00% downloading\n 75.50% downloading\n',
        );
      },
    );
    final file = await downloader.download(
      appId: '220',
      username: 'steamuser',
      stage: stage,
      onProgress: events.add,
    );
    expect(await file.exists(), isTrue);
    expect(events.any((e) => e.phase == DownloadPhase.downloading && e.fraction == 0.755), isTrue);
    expect(events.any((e) => e.phase == DownloadPhase.packing && e.downloadedBytes == 64 && e.totalBytes == 64), isTrue);
    expect(events.any((e) => e.phase == DownloadPhase.verifying && e.fraction == 1.0), isTrue);
  });

  test(
    'SteamDepotDownloader rejects symlink named .DepotDownloader on Linux',
    () async {
      final fakeBin = await File(p.join(temp.path, 'fake-depot-link'))
          .writeAsString('#!/bin/sh\n');
      final outside = await File(p.join(temp.path, 'outside.txt'))
          .writeAsString('secret');
      final stage = await Directory(p.join(temp.path, 'stage-link')).create();
      final downloader = SteamDepotDownloader(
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
              await File(p.join(outDir, 'game.bin')).writeAsString('ok');
              await Link(p.join(outDir, '.DepotDownloader'))
                  .create(outside.path);
              return FakeProcess(<int>[], exitCodeValue: 0);
            },
      );
      await expectLater(
        downloader.download(appId: '220', username: 'steamuser', stage: stage),
        throwsStateError,
      );
      expect(await outside.readAsString(), 'secret');
      expect(await stage.list().toList(), isEmpty);
    },
    skip: !Platform.isLinux,
  );

  test('SteamDepotDownloader cancels only its setsid process group on Linux', () async {
    final childPidFile = File(p.join(temp.path, 'grandchild.pid'));
    final helper = await File(p.join(temp.path, 'fake-depot-pg.sh')).writeAsString(
      '#!/bin/sh\nsleep 30 &\necho "\$!" > "${childPidFile.path}"\nexec sleep 30\n',
    );
    final chmod = await Process.run('chmod', ['700', helper.path]);
    expect(chmod.exitCode, 0);
    final stage = await Directory(p.join(temp.path, 'stage-pg')).create();
    final sentinel = await Process.start('sleep', ['30']);
    var sentinelExited = false;
    unawaited(sentinel.exitCode.then((_) => sentinelExited = true));
    var cancelNow = false;
    Timer? cancelTimer;
    int? grandchildPid;
    var grandchildConfirmedDead = false;
    String? procState(int pid) {
      final statFile = File('/proc/$pid/stat');
      if (!statFile.existsSync()) return null;
      try {
        final stat = statFile.readAsStringSync();
        final close = stat.lastIndexOf(')');
        if (close < 0 || close + 2 >= stat.length) return null;
        return stat[close + 2];
      } on FileSystemException {
        return null;
      }
    }

    try {
      final downloader = SteamDepotDownloader(
        executable: helper.path,
        environment: {'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin'},
      );
      cancelTimer = Timer(
        const Duration(milliseconds: 250),
        () => cancelNow = true,
      );
      await expectLater(
        downloader.download(
          appId: '220',
          username: 'steamuser',
          stage: stage,
          cancelled: () => cancelNow,
          timeout: const Duration(seconds: 15),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Download cancelled',
          ),
        ),
      );
      expect(await childPidFile.exists(), isTrue);
      grandchildPid = int.parse((await childPidFile.readAsString()).trim());
      bool grandchildDead() {
        final state = procState(grandchildPid!);
        return state == null || state == 'Z' || state == 'X';
      }

      try {
        await until(
          grandchildDead,
          timeout: const Duration(seconds: 2),
          interval: const Duration(milliseconds: 50),
          reason: 'Grandchild $grandchildPid survived process-group SIGKILL',
        );
        grandchildConfirmedDead = true;
      } on TimeoutException {
        grandchildConfirmedDead = false;
      }
      expect(
        grandchildConfirmedDead,
        isTrue,
        reason: 'Grandchild $grandchildPid survived process-group SIGKILL',
      );
      final sentinelState = procState(sentinel.pid);
      expect(sentinelState, isNotNull);
      expect(sentinelState, isNot(anyOf('Z', 'X')));
      expect(sentinelExited, isFalse);
      expect(await stage.list().toList(), isEmpty);
    } finally {
      cancelTimer?.cancel();
      if (grandchildPid != null && !grandchildConfirmedDead) {
        Process.killPid(grandchildPid, ProcessSignal.sigkill);
      }
      sentinel.kill(ProcessSignal.sigterm);
      await sentinel.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          sentinel.kill(ProcessSignal.sigkill);
          return -9;
        },
      );
    }
  }, skip: !Platform.isLinux);

  test('external store extensions must supply a non-null sha256 digest', () {
    const externalStore = <String, dynamic>{
      'id': 'store-custom',
      'kind': 'store',
      'repository': 'https://plugins.example.org/index.json',
      'authHost': 'api.example.com',
      'hosts': ['api.example.com'],
    };
    const bundledStore = <String, dynamic>{
      'id': 'store-gog',
      'kind': 'store',
      'repository': 'bundled',
      'authHost': 'www.gog.com',
      'hosts': ['www.gog.com'],
    };
    // External store cannot omit sha256 or spoof liveDownload.
    for (final bad in [
      {'id': '1', 'type': 'https', 'url': 'https://$host/a'},
      {'id': '1', 'type': 'https', 'url': 'https://$host/a', 'sha256': null},
      {'id': '1', 'type': 'https', 'url': 'https://$host/a', 'sha256': ''},
      {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': null,
        'liveDownload': true,
      },
    ]) {
      expect(
        () => checkedDownloadDigest(externalStore, bad),
        throwsStateError,
      );
    }
    expect(
      checkedDownloadDigest(externalStore, {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': digest,
      }),
      digest,
    );
    // Bundled store without liveDownload marker (export path) still requires sha256.
    expect(
      () => checkedDownloadDigest(bundledStore, {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': null,
      }),
      throwsStateError,
    );
    // Only server-tagged bundled liveDownload may pass null sha256.
    expect(
      checkedDownloadDigest(bundledStore, {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': null,
        'liveDownload': true,
      }),
      isNull,
    );
  });

  test(
    'external store spoofing liveDownload fails end-to-end download',
    () async {
      const extId = 'store-custom';
      final scripts = await Directory(p.join(temp.path, 'sources')).create();
      const script =
          '''
(api, op) => op === 'download'
  ? {id:'1', type:'https', url:'https://$host/unhashed.bin', sha256:null, liveDownload:true}
  : (api.emitBatch([{id:'1', title:'Custom', isAdult:false}]), {more:false})
''';
      final source = await File(p.join(scripts.path, '$extId.js'))
          .writeAsString(script);
      final indexFile = await File(p.join(temp.path, 'index.json'))
          .writeAsString(
            jsonEncode({
              'schema': 1,
              'extensions': [
                {
                  'id': extId,
                  'name': 'Custom Store',
                  'version': '1.0.0',
                  'kind': 'store',
                  'isAdult': false,
                  'hosts': [host],
                  'authHost': host,
                  'sha256': sha256
                      .convert(await source.readAsBytes())
                      .toString(),
                },
              ],
            }),
          );
      http.route = (uri, _) => uri.path == '/index.json'
          ? indexFile.readAsString()
          : File(p.join(temp.path, uri.path.substring(1))).readAsString();
      final manager = build(sources);
      await manager.install(trusted, extId);
      await manager.setCredential(extId, 'token');
      final cat = await manager.invoke(extId, 'refresh', {});
      await expectLater(
        manager.download(extId, '1', temp, snapshot: cat['snapshot'] as String),
        throwsStateError,
      );
    },
    skip: !linux,
  );

  test('resolveUrl enforces GOG paths and rejects removed/traversal URLs', () {
    for (final (store, okUrl) in [
      ('store-gog', 'https://www.gog.com/downloads/game/en1installer0'),
    ]) {
      expect(
        () => validateResolveUri(store, okUrl, Uri.parse(okUrl)),
        returnsNormally,
        reason: '$store $okUrl',
      );
    }

    for (final (store, badUrl) in [
      ('store-gog', 'https://www.gog.com/downloads/'),
      ('store-gog', 'https://www.gog.com/downloads/../account/logout'),
      ('store-gog', 'https://www.gog.com/downloads/%2e%2e/secret'),
      ('store-gog', 'https://www.gog.com/downloads/%2fsecret'),
      ('store-gog', 'https://www.gog.com/downloads/a//b'),
      ('store-gog', 'https://www.gog.com/downloads/game?extra=1'),
      ('store-gog', 'https://www.gog.com/downloads/game%0d%0a'),
      ('store-gog', 'https://www.gog.com/account/settings'),
      (
        'store-dlsite',
        'https://www.dlsite.com/home/download/=/product_id/RJ123456.html',
      ),
      (
        'store-denpasoft',
        'https://denpasoft.com/my-account/downloads/?download_file=pkg_1&order=wc_1',
      ),
      ('store-mangagamer', 'https://www.mangagamer.com/user/download/12'),
      ('store-unknown', 'https://example.com/downloads/12'),
    ]) {
      expect(
        () => validateResolveUri(store, badUrl, Uri.parse(badUrl)),
        throwsStateError,
        reason: '$store $badUrl',
      );
    }
  });

  test('standardOnly fails closed on missing isAdult for stores', () async {
    const extId = 'store-unrated';
    final scripts = await Directory(p.join(temp.path, 'sources')).create();
    const script = '''
(api) => {
  api.emitBatch([
    {id:'1', title:'Missing flag'},
    {id:'2', title:'Null flag', isAdult:null},
    {id:'3', title:'Explicit safe', isAdult:false},
    {id:'4', title:'Explicit adult', isAdult:true}
  ]);
  return {more:false};
}
''';
    final source = await File(p.join(scripts.path, '$extId.js'))
        .writeAsString(script);
    final indexFile = await File(p.join(temp.path, 'index.json')).writeAsString(
      jsonEncode({
        'schema': 1,
        'extensions': [
          {
            'id': extId,
            'name': 'Unrated Store',
            'version': '1.0.0',
            'kind': 'store',
            'isAdult': false,
            'hosts': [host],
            'authHost': host,
            'sha256': sha256.convert(await source.readAsBytes()).toString(),
          },
        ],
      }),
    );
    http.route = (uri, _) => uri.path == '/index.json'
        ? indexFile.readAsString()
        : File(p.join(temp.path, uri.path.substring(1))).readAsString();
    final manager = build(sources);
    await manager.install(trusted, extId);
    await manager.setCredential(extId, 'token');
    final res = await manager.invoke(extId, 'refresh', {});
    expect((res['items'] as List<dynamic>).cast<Json>().map((r) => r['id']), [
      '3',
    ]);
  }, skip: !linux);

  group('multi-account stores and Steam private credentials', () {
    test(
      'SteamCredential validates privateAppIds and keepCredentials updates',
      () {
        final parsed = SteamCredential.parse(
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'abc123',
            'username': 'reader',
            'os': 'windows',
            'privateAppIds': ['10', '200'],
          }),
        );
        expect(parsed.privateAppIds, ['10', '200']);
        expect(
          parsed.toStorageString(),
          contains('"privateAppIds":["10","200"]'),
        );

        final updated = SteamCredential.parseForUpdate(
          jsonEncode({
            'keepCredentials': true,
            'username': '',
            'os': 'linux',
            'privateAppIds': ['300'],
          }),
          existing: parsed,
        );
        expect(updated.steamId, '76561198000000001');
        expect(updated.apiKey, 'abc123');
        expect(updated.username, isNull);
        expect(updated.operatingSystem, 'linux');
        expect(updated.privateAppIds, ['300']);

        for (final bad in [
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'abc123',
            'privateAppIds': ['10', '10'],
          }),
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'abc123',
            'privateAppIds': ['0'],
          }),
          jsonEncode({
            'steamId': '76561198000000001',
            'apiKey': 'abc123',
            'privateAppIds': [for (var i = 1; i <= 101; i++) '$i'],
          }),
          jsonEncode({'keepCredentials': true, 'os': 'linux'}),
        ]) {
          expect(
            () => SteamCredential.parseForUpdate(bad),
            throwsFormatException,
            reason: bad,
          );
        }
      },
    );

    test('ExtensionLocks allows concurrent accounts and blocks exclusive mutations', () async {
      final locks = ExtensionLocks();
      final startedA = Completer<void>();
      final startedB = Completer<void>();
      final release = Completer<void>();

      final a = locks.account('store-steam', 'default', () async {
        startedA.complete();
        await release.future;
      });
      final b = locks.account('store-steam', 'jp', () async {
        startedB.complete();
        await release.future;
      });
      await Future.wait([startedA.future, startedB.future]);
      await expectLater(
        locks.account('store-steam', 'jp', () async {}),
        throwsStateError,
      );
      await expectLater(
        locks.exclusive('store-steam', () async {}),
        throwsStateError,
      );
      release.complete();
      await Future.wait([a, b]);

      final holdEx = Completer<void>();
      final startedEx = Completer<void>();
      final ex = locks.exclusive('store-steam', () async {
        startedEx.complete();
        await holdEx.future;
      });
      await startedEx.future;
      await expectLater(
        locks.account('store-steam', 'default', () async {}),
        throwsStateError,
      );
      holdEx.complete();
      await ex;
    });

    test(
      'ExtensionSecretStore enforces account-bound AAD and monotonic revision',
      () async {
        final extRoot = await Directory(p.join(temp.path, 'ext-multi'))
            .create();
        final store = ExtensionSecretStore(
          root: extRoot,
          secretKey: SecretKey(List.filled(32, 3)),
        );
        final data = {
          'id': 'store-steam',
          'repository': 'bundled',
          'authHost': 'api.steampowered.com',
          'approval': 'a' * 64,
          'generation': 'g1',
          'enabled': true,
        };
        await store.writeCredential(data, 'default-secret');
        await store.writeCredential(data, 'jp-secret', accountId: 'jp');
        expect(await store.secretFile('store-steam').exists(), isTrue);
        expect(
          await store.secretFile('store-steam', accountId: 'jp').exists(),
          isTrue,
        );
        expect(await store.readCredential(data), 'default-secret');
        expect(await store.readCredential(data, accountId: 'jp'), 'jp-secret');

        // Swapping secondary ciphertext into default filename must fail AAD.
        final jpBytes = await store
            .secretFile('store-steam', accountId: 'jp')
            .readAsBytes();
        await store.secretFile('store-steam').writeAsBytes(jpBytes);
        await expectLater(store.readCredential(data), throwsA(isA<Object>()));

        // Clearing secondary account deletes its file cleanly.
        await store.deleteCredential('store-steam', accountId: 'jp');
        expect(
          await store.secretFile('store-steam', accountId: 'jp').exists(),
          isFalse,
        );
      },
    );

    test('SteamDepotDownloader isolates secondary dirs and refuses to delete default root', () async {
      final baseDir = await Directory(p.join(temp.path, 'depot-iso')).create();
      final defaultMarker = await File(p.join(baseDir.path, 'default-token'))
          .writeAsString('keep');
      final jpDir = await Directory(p.join(baseDir.path, 'accounts', 'jp'))
          .create(recursive: true);
      final usDir = await Directory(p.join(baseDir.path, 'accounts', 'us'))
          .create(recursive: true);
      await File(p.join(jpDir.path, 'token')).writeAsString('jp');
      await File(p.join(usDir.path, 'token')).writeAsString('us');

      final downloader = SteamDepotDownloader(
        executable: '/usr/local/bin/DepotDownloader',
        dataDirectory: baseDir.path,
      );
      expect(downloader.resolveDataDirectory(), baseDir.path);
      expect(
        downloader.resolveDataDirectory(accountId: 'jp'),
        p.join(baseDir.path, 'accounts', 'jp'),
      );
      await expectLater(
        downloader.clearAccountSession('default'),
        throwsFormatException,
      );
      await downloader.clearAccountSession('jp');
      expect(await jpDir.exists(), isFalse);
      expect(await usDir.exists(), isTrue);
      expect(await defaultMarker.exists(), isTrue);

      await downloader.clearAllSecondarySessions();
      expect(await usDir.exists(), isFalse);
      expect(await defaultMarker.exists(), isTrue);
    });

    test('StoreAccountRegistry enforces 16-account limit with legacy default secret and setCredential checks capacity before writing', () async {
      final extRoot = await Directory(p.join(temp.path, 'ext-limit')).create();
      final secretStore = ExtensionSecretStore(
        root: extRoot,
        secretKey: SecretKey(List.filled(32, 8)),
      );
      final registry = StoreAccountRegistry(secretStore);
      for (var i = 1; i <= StoreAccountRegistry.maxAccounts; i++) {
        await registry.upsert(
          'store-steam',
          StoreAccountRecord(id: 'acct-$i', label: 'Account $i'),
          hasDefaultSecret: false,
        );
      }
      // Coexisting legacy default secret pushes total to 17 -> rejected.
      await expectLater(
        registry.list('store-steam', hasDefaultSecret: true),
        throwsStateError,
      );
      await expectLater(
        registry.upsert(
          'store-steam',
          const StoreAccountRecord(id: 'acct-1', label: 'Updated'),
          hasDefaultSecret: true,
        ),
        throwsStateError,
      );

      // setCredential must reject the 17th account without writing a secret file.
      final manager = Extensions(
        root: extRoot,
        bundled: sources,
        worker: ExtensionWorker(''),
        secretKey: SecretKey(List.filled(32, 8)),
      );
      await manager.install('bundled', 'store-steam');
      await expectLater(
        manager.setCredential(
          'store-steam',
          '76561198000000099:key99',
          accountId: 'overflow',
          label: 'Overflow',
        ),
        throwsStateError,
      );
      expect(
        await secretStore
            .secretFile('store-steam', accountId: 'overflow')
            .exists(),
        isFalse,
      );
      // Replacing an existing credential still advances revision via random nonce
      // without rewriting the installation manifest.
      await manager.setCredential(
        'store-steam',
        '76561198000000001:key1',
        accountId: 'acct-1',
      );
      final manifestFile = secretStore.extensionFile('store-steam', 'json');
      final manifestBefore = await manifestFile.readAsString();
      final revBefore =
          (((await manager.catalog())['extensions'] as List<Json>).singleWhere(
                (r) => r['id'] == 'store-steam',
              ))['revision']
              as String;
      await manager.setCredential(
        'store-steam',
        '76561198000000001:key1',
        accountId: 'acct-1',
      );
      final revAfter =
          (((await manager.catalog())['extensions'] as List<Json>).singleWhere(
                (r) => r['id'] == 'store-steam',
              ))['revision']
              as String;
      expect(revAfter, isNot(revBefore));
      expect(await manifestFile.readAsString(), manifestBefore);
    });
  });

  test(
    'StoreCatalogCache returns empty unsynced catalog for missing or stale caches while download stays fail-closed',
    () async {
      final extTemp = testFolder('vnv-cache-stale-');
      final secretKey = SecretKey(List<int>.generate(32, (i) => i + 1));
      final secrets = ExtensionSecretStore(root: extTemp, secretKey: secretKey);
      final cache = StoreCatalogCache(secrets: secrets, standardOnly: true);
      final data = <String, dynamic>{
        'id': 'store-steam',
        'kind': 'store',
        'repository': 'bundled',
        'authHost': 'api.steampowered.com',
        'hosts': ['api.steampowered.com', 'store.steampowered.com'],
        'enabled': true,
        'approval': 'a' * 64,
      };
      await secrets.writeCredential(data, '76561198000000001:key1');

      // 1. Missing .purchases file -> empty catalog on browse, StateError on download.
      expect(
        await cache.loadOrRefresh(
          data,
          false,
          1,
          run: (_, _) async => fail('Should not run sync'),
        ),
        {'items': <Json>[], 'more': false, 'syncedAt': '', 'snapshot': ''},
      );
      await expectLater(
        cache.loadOrRefresh(
          data,
          false,
          1,
          requireProduct: '70',
          run: (_, _) async => {},
        ),
        throwsStateError,
      );

      // Seed a valid snapshot under approval='a'*64 and standardOnly=true.
      final seeded = await cache.loadOrRefresh(
        data,
        true,
        1,
        run: (_, _) async => {
          'items': [
            {'id': '70', 'title': 'Half-Life', 'isAdult': false},
          ],
          'more': false,
        },
      );
      expect(seeded['items'], hasLength(1));
      final cacheFile = secrets.purchasesFile('store-steam');
      expect(await cacheFile.exists(), isTrue);

      // 2a. Approval digest changed -> download stays fail-closed; browse clears and returns empty.
      final upgraded = {...data, 'approval': 'b' * 64};
      await expectLater(
        cache.loadOrRefresh(
          upgraded,
          false,
          1,
          requireProduct: '70',
          run: (_, _) async => {},
        ),
        throwsStateError,
      );
      expect(await cacheFile.exists(), isTrue);
      expect(
        await cache.loadOrRefresh(
          upgraded,
          false,
          1,
          run: (_, _) async => fail('Should not run sync'),
        ),
        {'items': <Json>[], 'more': false, 'syncedAt': '', 'snapshot': ''},
      );
      expect(await cacheFile.exists(), isFalse);

      // 2b. Policy (standardOnly) changed -> download stays fail-closed; browse clears and returns empty.
      await cache.loadOrRefresh(
        data,
        true,
        1,
        run: (_, _) async => {
          'items': [
            {'id': '70', 'title': 'Half-Life', 'isAdult': false},
          ],
          'more': false,
        },
      );
      final unrestricted = StoreCatalogCache(
        secrets: secrets,
        standardOnly: false,
      );
      await expectLater(
        unrestricted.loadOrRefresh(
          data,
          false,
          1,
          requireProduct: '70',
          run: (_, _) async => {},
        ),
        throwsStateError,
      );
      expect(await cacheFile.exists(), isTrue);
      expect(
        await unrestricted.loadOrRefresh(
          data,
          false,
          1,
          run: (_, _) async => fail('Should not run sync'),
        ),
        {'items': <Json>[], 'more': false, 'syncedAt': '', 'snapshot': ''},
      );
      expect(await cacheFile.exists(), isFalse);

      // 2c. Legacy pre-schemaVersion snapshot -> download stays fail-closed;
      // browse clears and returns empty so StoresController triggers a resync.
      final legacyContext = utf8.encode(
        jsonEncode([
          'catalog',
          secrets.secretContext(data),
          data['approval'],
          true,
        ]),
      );
      await secrets.writeSealed(
        cacheFile,
        jsonEncode({
          'items': [
            {'id': '70', 'title': 'Half-Life', 'isAdult': false},
          ],
          'syncedAt': '2026-12-28T01:39:00Z',
        }),
        aad: legacyContext,
      );
      expect(await cache.findCachedProduct(data, '70'), containsPair('title', 'Half-Life'));
      await expectLater(
        cache.loadOrRefresh(
          data,
          false,
          1,
          requireProduct: '70',
          run: (_, _) async => {},
        ),
        throwsStateError,
      );
      expect(await cacheFile.exists(), isTrue);
      expect(
        await cache.loadOrRefresh(
          data,
          false,
          1,
          run: (_, _) async => fail('Should not run sync'),
        ),
        {'items': <Json>[], 'more': false, 'syncedAt': '', 'snapshot': ''},
      );
      expect(await cacheFile.exists(), isFalse);

      // 2d. schemaVersion: 2 snapshot -> readCachedProducts/findCachedProduct
      // keep reading it, download stays fail-closed, and browse clears it so
      // StoresController auto-resyncs games-only on upgrade to v3.
      await secrets.writeSealed(
        cacheFile,
        jsonEncode({
          'schemaVersion': 2,
          'items': [
            {'id': 'RJ100001', 'title': 'Old Item', 'isAdult': false},
          ],
          'syncedAt': '2026-12-29T00:00:00Z',
        }),
        aad: legacyContext,
      );
      expect(
        await cache.findCachedProduct(data, 'RJ100001'),
        containsPair('title', 'Old Item'),
      );
      await expectLater(
        cache.loadOrRefresh(
          data,
          false,
          1,
          requireProduct: 'RJ100001',
          run: (_, _) async => {},
        ),
        throwsStateError,
      );
      expect(await cacheFile.exists(), isTrue);
      expect(
        await cache.loadOrRefresh(
          data,
          false,
          1,
          run: (_, _) async => fail('Should not run sync'),
        ),
        {'items': <Json>[], 'more': false, 'syncedAt': '', 'snapshot': ''},
      );
      expect(await cacheFile.exists(), isFalse);

      // 3. Extensions.install clears default and secondary .purchases on approval change.
      final bundledDir = testFolder('vnv-bundled-upgrade-');
      final sourcesDir = Directory(p.join(bundledDir.path, 'sources'));
      await sourcesDir.create(recursive: true);
      Future<void> writeBundled(String version, String source) async {
        final srcFile = File(p.join(sourcesDir.path, 'store-steam.js'));
        await srcFile.writeAsString(source);
        final digest = sha256.convert(utf8.encode(source)).toString();
        await File(p.join(bundledDir.path, 'index.json')).writeAsString(
          jsonEncode({
            'schema': 1,
            'extensions': [
              {
                'id': 'store-steam',
                'kind': 'store',
                'name': 'Steam',
                'version': version,
                'hosts': ['api.steampowered.com', 'store.steampowered.com'],
                'authHost': 'api.steampowered.com',
                'isAdult': false,
                'sha256': digest,
              },
            ],
          }),
        );
      }

      await writeBundled('1.0.0', '() => ({items:[],more:false})');
      final installRoot = testFolder('vnv-install-upgrade-');
      final installSecrets = ExtensionSecretStore(
        root: installRoot,
        secretKey: secretKey,
      );
      final manager = Extensions(
        root: installRoot,
        bundled: bundledDir,
        worker: ExtensionWorker(''),
        secretKey: secretKey,
      );
      await manager.install('bundled', 'store-steam');
      final defaultCache = installSecrets.purchasesFile('store-steam');
      final altCache = installSecrets.purchasesFile(
        'store-steam',
        accountId: 'alt',
      );
      await defaultCache.writeAsString('{"value":"stale-default"}');
      await altCache.writeAsString('{"value":"stale-alt"}');
      await writeBundled('1.0.1', '() => ({items:[],more:false,v:2})');
      await manager.install('bundled', 'store-steam');
      expect(await defaultCache.exists(), isFalse);
      expect(await altCache.exists(), isFalse);
    },
  );
}
