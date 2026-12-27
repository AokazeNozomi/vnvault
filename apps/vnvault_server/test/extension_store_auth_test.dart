import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/extensions/domain/store_credential.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/extensions/storage/secret_store.dart';
import 'package:vnvault_server/src/extensions/stores/dlsite_worker.dart';
import 'package:vnvault_server/src/extensions/stores/store_auth_client.dart';
import 'package:vnvault_server/src/extensions/stores/store_session_manager.dart';
import 'package:vnvault_server/src/extensions/stores/store_sync_runner.dart';

import 'support/extension_fixtures.dart';
import 'support/test_folder.dart';

void main() {
  final worker = extensionWorker();
  final linux = hasNativeWorker(worker);
  final sources = extensionSources();
  final bundled = hasBundledExtensions(sources);
  const host = extensionTestHost;

  test('StoreSyncRunner refreshes valid accounts independently', () async {
    final calls = <String>[];
    final runner = StoreSyncRunner(
      hasSecretKey: () => true,
      catalog: () async => {
        'extensions': [
          {
            'id': 'store-steam',
            'kind': 'store',
            'enabled': true,
            'configured': true,
            'credentialInvalid': false,
            'accounts': [
              {
                'id': 'default',
                'configured': true,
                'credentialInvalid': false,
              },
              {'id': 'bad', 'configured': true, 'credentialInvalid': true},
              {'id': 'jp', 'configured': true, 'credentialInvalid': false},
            ],
          },
        ],
      },
      refresh: (id, accountId) async {
        calls.add('$id:$accountId');
        if (accountId == 'default') throw StateError('transient');
        return {};
      },
    );
    await runner.syncConfigured();
    expect(calls, ['store-steam:default', 'store-steam:jp']);
  });

  test('Extensions rejects non-default accounts on metadata extensions and advances revision on add/remove', () async {
    final extRoot = testFolder('ext-meta-acct-');
    final manager = Extensions(
      root: extRoot,
      bundled: sources,
      worker: ExtensionWorker(''),
      secretKey: SecretKey(List.filled(32, 5)),
    );
    await manager.install('bundled', 'metadata-vndb');
    await expectLater(
      manager.setCredential('metadata-vndb', 'tok', accountId: 'alt'),
      throwsFormatException,
    );
    await expectLater(
      manager.invoke('metadata-vndb', 'search', {}, accountId: 'alt'),
      throwsFormatException,
    );

    await manager.install('bundled', 'store-steam');
    final initial = ((await manager.catalog())['extensions'] as List<Json>)
        .singleWhere((r) => r['id'] == 'store-steam');
    final rev0 = initial['revision'] as String;
    await manager.setCredential(
      'store-steam',
      '76561198000000001:key1',
      accountId: 'jp',
      label: 'JP Alt',
    );
    final afterAdd = ((await manager.catalog())['extensions'] as List<Json>)
        .singleWhere((r) => r['id'] == 'store-steam');
    final rev1 = afterAdd['revision'] as String;
    expect(rev1, isNot(rev0));
    final accounts = (afterAdd['accounts'] as List<dynamic>).cast<Json>();
    expect(accounts.single['id'], 'jp');
    expect(accounts.single['label'], 'JP Alt');
    expect(accounts.single.containsKey('apiKey'), isFalse);
    expect(accounts.single.containsKey('steamId'), isFalse);

    await manager.setCredential('store-steam', '', accountId: 'jp');
    final afterRemove =
        ((await manager.catalog())['extensions'] as List<Json>).singleWhere(
          (r) => r['id'] == 'store-steam',
        );
    final rev2 = afterRemove['revision'] as String;
    expect(rev2, isNot(rev0));
    expect(rev2, isNot(rev1));
    expect(afterRemove['accounts'], isEmpty);
  });

  group('Non-cookie store auth, .session separation and DLsite worker', () {
    test('session file updates do not change revision and clear with credential', () async {
      final extRoot = testFolder('vnv-sess-');
      final secretStore = ExtensionSecretStore(
        root: extRoot,
        secretKey: SecretKey(List.filled(32, 9)),
      );
      final manager = Extensions(
        root: extRoot,
        bundled: sources,
        worker: ExtensionWorker(''),
        secretKey: secretStore.secretKey,
      );
      await manager.install('bundled', 'store-gog');
      await manager.setCredential(
        'store-gog',
        jsonEncode({'type': 'gog_oauth', 'refreshToken': 'rt-1'}),
      );
      String currentRev(Json cat) =>
          ((cat['extensions'] as List<Json>).singleWhere(
                (r) => r['id'] == 'store-gog',
              ))['revision']
              as String;
      final revBefore = currentRev(await manager.catalog());
      final data = <String, dynamic>{
        'id': 'store-gog',
        'repository': 'bundled',
        'authHost': 'www.gog.com',
      };
      await secretStore.writeSession(data, {'accessToken': 'at-1'});
      expect(await secretStore.readSession(data), {'accessToken': 'at-1'});
      expect(currentRev(await manager.catalog()), revBefore);

      // Corrupt session fails soft to null instead of throwing.
      await secretStore.sessionFile('store-gog').writeAsString('{bad');
      expect(await secretStore.readSession(data), isNull);

      // Replacing credential removes old session.
      await secretStore.writeSession(data, {'accessToken': 'at-2'});
      await manager.setCredential(
        'store-gog',
        jsonEncode({'type': 'gog_oauth', 'refreshToken': 'rt-2'}),
      );
      expect(await secretStore.sessionFile('store-gog').exists(), isFalse);
      expect(currentRev(await manager.catalog()), isNot(revBefore));

      // Removing credential removes session too.
      await secretStore.writeSession(data, {'accessToken': 'at-3'});
      await manager.setCredential('store-gog', '');
      expect(await secretStore.sessionFile('store-gog').exists(), isFalse);
    }, skip: !bundled);

    test('StoreAuthClient handles GOG OAuth, itch PKCE single-use state and JAST login', () async {
      final fixture = FakeTransport();
      var now = DateTime.utc(2026, 12, 27, 12);
      final auth = StoreAuthClient(
        itchClientId: 'itch-client-1',
        transport: fixture,
        clock: () => now,
      );

      // GOG start + full redirect URL code exchange + refresh rotation.
      final gogStart = auth.startGogOAuth();
      expect(gogStart['authorizeUrl'], contains('https://auth.gog.com/auth'));
      fixture.route = (uri, body) async {
        expect(uri.toString(), 'https://auth.gog.com/token');
        expect(
          fixture.lastContentType?.mimeType,
          'application/x-www-form-urlencoded',
        );
        if (body!.contains('grant_type=authorization_code')) {
          expect(body, contains('code=abc123'));
          return jsonEncode({
            'access_token': 'gog-at-1',
            'refresh_token': 'gog-rt-1',
            'expires_in': 3600,
          });
        }
        return jsonEncode({
          'access_token': 'gog-at-2',
          'refresh_token': 'gog-rt-2',
          'expires_in': 3600,
        });
      };
      final exchanged = await auth.exchangeGogCode(
        'https://embed.gog.com/on_login_success?origin=client&code=abc123',
      );
      expect(exchanged.accessToken, 'gog-at-1');
      expect(exchanged.refreshToken, 'gog-rt-1');
      final refreshed = await auth.refreshGogToken('gog-rt-1');
      expect(refreshed.accessToken, 'gog-at-2');
      expect(refreshed.refreshToken, 'gog-rt-2');

      // itch.io PKCE single-use state rejects replay.
      final itchStart = auth.startItchOAuth();
      expect(itchStart['authorizeUrl'], contains('code_challenge_method=S256'));
      fixture.route = (uri, body) async {
        expect(uri.toString(), 'https://api.itch.io/oauth/token');
        expect(body, contains('code_verifier='));
        return jsonEncode({'access_token': 'itch-at-1'});
      };
      final itchTokens = await auth.exchangeItchCode(
        'itch-code',
        itchStart['state'] as String,
      );
      expect(itchTokens.accessToken, 'itch-at-1');
      await expectLater(
        auth.exchangeItchCode('itch-code', itchStart['state'] as String),
        throwsFormatException,
      );

      // JAST login parses JWT exp and maps 401 to store_session_expired.
      final exp = now.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
      final jwt =
          'h.${base64Url.encode(utf8.encode(jsonEncode({'exp': exp}))).replaceAll('=', '')}.s';
      fixture.route = (uri, body) async {
        expect(
          uri.toString(),
          'https://app.jaststore.com/api/v2/shop/customers/token',
        );
        return jsonEncode({'token': jwt});
      };
      final jast = await auth.loginJast('u@example.com', 'pw');
      expect(jast.token, jwt);
      expect(jast.expiresAt.millisecondsSinceEpoch ~/ 1000, exp);

      fixture.route = (_, _) async => throw const UpstreamHttpException(401);
      await expectLater(
        auth.loginJast('u@example.com', 'wrong'),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.storeSessionExpired,
          ),
        ),
      );
    });

    test('DlsiteWorker maps error codes and Extensions retries once on expired session', () async {
      final extRoot = testFolder('vnv-dlsite-');
      final fakeExe = File(p.join(extRoot.path, 'python'))
        ..writeAsStringSync('stub');
      final fakeScript = File(p.join(extRoot.path, 'worker.py'))
        ..writeAsStringSync('stub');

      final calls = <Json>[];
      var failFirstPurchases = true;
      var challengeNext = false;

      Future<Process> fakeStart(
        String executable,
        List<String> arguments, {
        required Map<String, String> environment,
        required bool includeParentEnvironment,
      }) async {
        expect(includeParentEnvironment, isFalse);
        expect(environment['PYTHONDONTWRITEBYTECODE'], '1');
        expect(arguments, ['-I', '-B', fakeScript.path]);
        return FakeDlsiteProcess((req) async {
          calls.add(req);
          if (req['op'] == 'login') {
            if (challengeNext) {
              return (1, {'ok': false, 'error': 'challenge'});
            }
            return (
              0,
              {
                'ok': true,
                'cookies': [
                  {
                    'name': 'sid',
                    'value': 'v${calls.length}',
                    'domain': 'play.dlsite.com',
                    'path': '/',
                  },
                ],
              },
            );
          }
          if (req['op'] == 'purchases') {
            if (failFirstPurchases) {
              failFirstPurchases = false;
              return (1, {'ok': false, 'error': 'session'});
            }
            return (
              0,
              {
                'ok': true,
                'items': [
                  {'id': 'RJ123456', 'title': 'Safe VN', 'isAdult': false},
                  {'id': 'RJ999999', 'title': 'Adult VN', 'isAdult': true},
                ],
              },
            );
          }
          if (req['op'] == 'download') {
            final outDir = Directory(req['outputDir'] as String);
            final data = utf8.encode('archive-bytes');
            final digest = sha256.convert(data).toString();
            await File(p.join(outDir.path, digest)).writeAsBytes(data);
            return (0, {'ok': true, 'sha256': digest, 'bytes': data.length});
          }
          return (1, {'ok': false, 'error': 'invalid'});
        });
      }

      final dlsiteWorker = DlsiteWorker(
        executable: fakeExe.path,
        scriptPath: fakeScript.path,
        startProcess: fakeStart,
      );
      final manager = Extensions(
        root: extRoot,
        bundled: sources,
        worker: ExtensionWorker(''),
        secretKey: SecretKey(List.filled(32, 3)),
        standardOnly: true,
        dlsiteWorker: dlsiteWorker,
      );
      await manager.install('bundled', 'store-dlsite');
      await manager.setCredential(
        'store-dlsite',
        jsonEncode({
          'auth': 'dlsite_login',
          'loginId': 'user@example.com',
          'password': 'secret',
        }),
      );
      final cat = await manager.invoke('store-dlsite', 'refresh', {});
      expect(cat['items'], [
        {
          'id': 'RJ123456',
          'title': 'Safe VN',
          'isAdult': false,
          'canDownload': true,
        },
      ]);
      // login (save), purchases (session error), login (retry), purchases (ok)
      expect(calls.map((c) => c['op']).toList(), [
        'login',
        'purchases',
        'login',
        'purchases',
      ]);

      final staged = await manager.download(
        'store-dlsite',
        'RJ123456',
        extRoot,
        snapshot: cat['snapshot'] as String,
      );
      expect(await staged.readAsString(), 'archive-bytes');

      challengeNext = true;
      await expectLater(
        dlsiteWorker.login(loginId: 'user@example.com', password: 'secret'),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.dlsiteChallengeRequired,
          ),
        ),
      );
    }, skip: !bundled);

    test('GOG and JAST refresh expired tokens transparently on 401 without bumping revision', () async {
      final fixture = FakeTransport();
      final extRoot = testFolder('vnv-refresh-');
      final auth = StoreAuthClient(transport: fixture);
      final manager = buildExtensions(
        root: extRoot,
        bundled: sources,
        worker: worker,
        transport: fixture,
        secretKey: SecretKey(List.filled(32, 4)),
        storeAuth: auth,
      );
      await manager.install('bundled', 'store-jast');
      var jastTokenNum = 0;
      var failFirstCatalog = true;
      fixture.routeWithAuth = (uri, body, authorization) async {
        if (uri.host == 'app.jaststore.com' &&
            uri.path == '/api/v2/shop/customers/token') {
          return jsonEncode({'token': 'jast-jwt-${++jastTokenNum}'});
        }
        if (uri.host == 'app.jaststore.com' &&
            uri.path == '/api/v2/shop/account/user-games') {
          if (failFirstCatalog) {
            failFirstCatalog = false;
            throw const UpstreamHttpException(401);
          }
          expect(authorization, 'Bearer jast-jwt-2');
          return jsonEncode({
            'products': [
              {
                'id': 42,
                'name': 'Safe JAST Game',
                'isAdult': false,
                'game': {
                  'translations': {
                    'en_US': {'id': 7},
                  },
                },
              },
            ],
            'pages': 1,
          });
        }
        if (uri.host == 'app.jaststore.com' &&
            uri.path == '/api/v2/shop/account/game-translations/7') {
          return jsonEncode({
            'gamePathLinks': [
              {
                'gameId': 42,
                'gameLinkId': 99,
                'platforms': ['windows'],
                'isOutdated': false,
              },
            ],
          });
        }
        if (uri.host == 'app.jaststore.com' &&
            uri.path == '/api/v2/shop/account/user-games/generate-link') {
          expect(jsonDecode(body!), {
            'gameId': 42,
            'gameLinkId': 99,
            'downloaded': false,
          });
          return jsonEncode({'url': 'https://$host/jast/game.zip'});
        }
        throw StateError('Unexpected URI $uri');
      };
      await manager.setCredential(
        'store-jast',
        jsonEncode({
          'auth': 'jast_login',
          'email': 'u@example.com',
          'password': 'pw',
        }),
      );
      final revBefore =
          (((await manager.catalog())['extensions'] as List<Json>).singleWhere(
                (r) => r['id'] == 'store-jast',
              ))['revision']
              as String;
      final cat = await manager.invoke('store-jast', 'refresh', {});
      expect((cat['items'] as List).single['id'], '42');
      final revAfter =
          (((await manager.catalog())['extensions'] as List<Json>).singleWhere(
                (r) => r['id'] == 'store-jast',
              ))['revision']
              as String;
      expect(revAfter, revBefore);

      final dl = await manager.download(
        'store-jast',
        '42',
        extRoot,
        snapshot: cat['snapshot'] as String,
      );
      expect(fixture.requested?.toString(), 'https://$host/jast/game.zip');
      expect(fixture.auth, isNull);
      expect(p.basename(dl.path), '0' * 64);
    }, skip: !linux || !bundled);

    test('StoreAuthClient.refreshItchToken rotates tokens and maps 400/401 to storeSessionExpired', () async {
      final fixture = FakeTransport();
      final auth = StoreAuthClient(
        itchClientId: 'itch-client-1',
        transport: fixture,
        clock: () => DateTime.utc(2026, 12, 27, 12),
      );
      fixture.route = (uri, body) async {
        expect(uri.toString(), 'https://api.itch.io/oauth/token');
        expect(body, contains('grant_type=refresh_token'));
        expect(body, contains('client_id=itch-client-1'));
        expect(body, contains('refresh_token=itch-rt-1'));
        return jsonEncode({
          'access_token': 'itch-at-2',
          'refresh_token': 'itch-rt-2',
          'expires_in': 3600,
        });
      };
      final refreshed = await auth.refreshItchToken('itch-rt-1');
      expect(refreshed.accessToken, 'itch-at-2');
      expect(refreshed.refreshToken, 'itch-rt-2');
      expect(refreshed.expiresAt, DateTime.utc(2026, 12, 27, 13));

      for (final status in [400, 401]) {
        fixture.route = (_, _) async => throw UpstreamHttpException(status);
        await expectLater(
          auth.refreshItchToken('itch-rt-2'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.storeSessionExpired,
            ),
          ),
        );
      }
    });

    test('StoreSessionManager persists rotated GOG and itch refresh tokens to .secret without dropping .session', () async {
      final extRoot = testFolder('vnv-rotate-');
      final secrets = ExtensionSecretStore(
        root: extRoot,
        secretKey: SecretKey(List.filled(32, 11)),
      );
      final fixture = FakeTransport();
      var now = DateTime.utc(2026, 12, 27, 12);
      final auth = StoreAuthClient(
        itchClientId: 'itch-client-1',
        transport: fixture,
        clock: () => now,
      );
      final manager = StoreSessionManager(
        secrets: secrets,
        storeAuth: auth,
        clock: () => now,
      );

      final gogData = <String, dynamic>{
        'id': 'store-gog',
        'repository': 'bundled',
        'authHost': 'www.gog.com',
      };
      await secrets.writeCredential(
        gogData,
        const GogOAuthCredential(refreshToken: 'gog-rt-1').toStorageString(),
      );
      var gogRefreshCall = 0;
      fixture.route = (uri, body) async {
        gogRefreshCall++;
        if (gogRefreshCall == 1) {
          expect(body, contains('refresh_token=gog-rt-1'));
          return jsonEncode({
            'access_token': 'gog-at-1',
            'refresh_token': 'gog-rt-2',
            'expires_in': 3600,
          });
        }
        expect(body, contains('refresh_token=gog-rt-2'));
        return jsonEncode({
          'access_token': 'gog-at-2',
          'refresh_token': 'gog-rt-2',
          'expires_in': 3600,
        });
      };
      final gogFirst = await manager.resolveBearerToken(
        gogData,
        const GogOAuthCredential(refreshToken: 'gog-rt-1'),
        accountId: defaultStoreAccountId,
        forceRefresh: true,
      );
      expect(gogFirst, 'gog-at-1');
      expect(
        await secrets.readSession(gogData),
        containsPair('accessToken', 'gog-at-1'),
      );
      final rotatedGogSecret = StoreCredential.parse(
        gogData,
        (await secrets.readCredential(gogData))!,
        const {},
      ) as GogOAuthCredential;
      expect(rotatedGogSecret.refreshToken, 'gog-rt-2');

      // Deleting .session afterward must still refresh using the rotated token.
      await secrets.deleteSession('store-gog');
      final gogSecond = await manager.resolveBearerToken(
        gogData,
        rotatedGogSecret,
        accountId: defaultStoreAccountId,
        forceRefresh: true,
      );
      expect(gogSecond, 'gog-at-2');
      // Unchanged refresh token must not rewrite .secret or change revision.
      final secretDigestBefore = sha256
          .convert(await secrets.secretFile('store-gog').readAsBytes())
          .toString();
      now = now.add(const Duration(hours: 2));
      await manager.resolveBearerToken(
        gogData,
        rotatedGogSecret,
        accountId: defaultStoreAccountId,
      );
      expect(
        sha256
            .convert(await secrets.secretFile('store-gog').readAsBytes())
            .toString(),
        secretDigestBefore,
      );

      final itchData = <String, dynamic>{
        'id': 'store-itch',
        'repository': 'bundled',
        'authHost': 'api.itch.io',
      };
      const itchInitial = ItchOAuthCredential(
        accessToken: 'itch-at-1',
        refreshToken: 'itch-rt-1',
      );
      await secrets.writeCredential(itchData, itchInitial.toStorageString());
      var itchCall = 0;
      fixture.route = (uri, body) async {
        itchCall++;
        if (itchCall == 1) {
          expect(body, contains('refresh_token=itch-rt-1'));
          return jsonEncode({
            'access_token': 'itch-at-2',
            'refresh_token': 'itch-rt-2',
            'expires_in': 3600,
          });
        }
        expect(body, contains('refresh_token=itch-rt-2'));
        return jsonEncode({
          'access_token': 'itch-at-3',
          'refresh_token': 'itch-rt-2',
          'expires_in': 3600,
        });
      };
      expect(
        await manager.resolveBearerToken(
          itchData,
          itchInitial,
          accountId: defaultStoreAccountId,
          forceRefresh: true,
        ),
        'itch-at-2',
      );
      expect(
        await secrets.readSession(itchData),
        containsPair('accessToken', 'itch-at-2'),
      );
      await secrets.deleteSession('store-itch');
      final rotatedItch = StoreCredential.parse(
        itchData,
        (await secrets.readCredential(itchData))!,
        const {},
      ) as ItchOAuthCredential;
      expect(rotatedItch.refreshToken, 'itch-rt-2');
      expect(
        await manager.resolveBearerToken(
          itchData,
          rotatedItch,
          accountId: defaultStoreAccountId,
          forceRefresh: true,
        ),
        'itch-at-3',
      );
      expect(manager.isRefreshable(itchInitial), isTrue);
      expect(
        manager.isRefreshable(const ItchOAuthCredential(accessToken: 'only-at')),
        isFalse,
      );
      expect(
        manager.isRefreshable(const ApiTokenCredential(token: 'k')),
        isFalse,
      );
    });

    test('DlsiteWorker validates malformed JSON list items and accepts symlinked executable', () async {
      final extRoot = testFolder('vnv-dlsite-sym-');
      final realExe = File(p.join(extRoot.path, 'python3.11'))
        ..writeAsStringSync('stub');
      final script = File(p.join(extRoot.path, 'worker.py'))
        ..writeAsStringSync('stub');
      String exePath = realExe.path;
      if (!Platform.isWindows) {
        final link = await Link(p.join(extRoot.path, 'python3'))
            .create(realExe.path);
        exePath = link.path;
      }
      var mode = 'bad-cookies';
      final dlsite = DlsiteWorker(
        executable: exePath,
        scriptPath: script.path,
        startProcess: (exec, args, {required environment, required includeParentEnvironment}) async =>
            FakeDlsiteProcess((req) async => switch (mode) {
              'bad-cookies' => (0, {'ok': true, 'cookies': ['not-a-map']}),
              'bad-items' => (0, {'ok': true, 'items': [123]}),
              _ => (0, {'ok': true, 'items': <Json>[], 'cookies': ['bad']}),
            }),
      );
      await expectLater(
        dlsite.login(loginId: 'u', password: 'p'),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.storeSessionExpired,
          ),
        ),
      );
      mode = 'bad-items';
      await expectLater(
        dlsite.purchases(cookies: const [], standardOnly: true),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.failed,
          ),
        ),
      );
      mode = 'bad-refreshed';
      await expectLater(
        dlsite.purchases(cookies: const [], standardOnly: true),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.failed,
          ),
        ),
      );
    });

    test('itch.io OAuth refreshes on 401 and non-refreshable itch 401 maps to storeSessionExpired', () async {
      final fixture = FakeTransport();
      final extRoot = testFolder('vnv-itch-refresh-');
      final auth = StoreAuthClient(
        itchClientId: 'itch-client-1',
        transport: fixture,
      );
      final manager = buildExtensions(
        root: extRoot,
        bundled: sources,
        worker: worker,
        transport: fixture,
        secretKey: SecretKey(List.filled(32, 6)),
        storeAuth: auth,
      );
      await manager.install('bundled', 'store-itch');
      await manager.setCredential(
        'store-itch',
        const ItchOAuthCredential(
          accessToken: 'at-old',
          refreshToken: 'rt-1',
        ).toStorageString(),
      );
      var failFirst = true;
      fixture.routeWithAuth = (uri, body, authorization) async {
        if (uri.toString() == 'https://api.itch.io/oauth/token') {
          return jsonEncode({
            'access_token': 'at-new',
            'refresh_token': 'rt-2',
            'expires_in': 3600,
          });
        }
        if (failFirst) {
          failFirst = false;
          throw const UpstreamHttpException(401);
        }
        expect(authorization, 'Bearer at-new');
        final page = int.parse(uri.queryParameters['page'] ?? '1');
        return jsonEncode({
          'page': page,
          'owned_keys': page == 1
              ? [
                  {
                    'id': 10,
                    'game_id': 99,
                    'game': {'id': 99, 'title': 'Itch VN', 'sensitive': false},
                  },
                ]
              : <Json>[],
        });
      };
      final cat = await manager.invoke('store-itch', 'refresh', {});
      expect((cat['items'] as List).single['id'], '99');

      // Non-refreshable itch API key maps 401 to storeSessionExpired.
      await manager.setCredential('store-itch', 'api-key-only');
      fixture.routeWithAuth = (_, _, _) async =>
          throw const UpstreamHttpException(401);
      await expectLater(
        manager.invoke('store-itch', 'refresh', {}),
        throwsA(
          isA<DownloadFailureException>().having(
            (e) => e.reason,
            'reason',
            DownloadFailureReason.storeSessionExpired,
          ),
        ),
      );
    }, skip: !linux || !bundled);

    test('GOG rejects oauth exchange before transport when manifest version is below 1.0.1', () async {
      final fixture = FakeTransport();
      final extRoot = testFolder('vnv-gog-old-');
      final manager = buildExtensions(
        root: extRoot,
        bundled: sources,
        worker: ExtensionWorker(''),
        transport: fixture,
        storeAuth: StoreAuthClient(transport: fixture),
      );
      await manager.install('bundled', 'store-gog');
      final manifestFile = File(p.join(extRoot.path, 'store-gog.json'));
      final manifest = jsonDecode(await manifestFile.readAsString()) as Json;
      manifest['version'] = '1.0.0';
      await manifestFile.writeAsString(jsonEncode(manifest));
      await expectLater(
        manager.setCredential(
          'store-gog',
          jsonEncode({'auth': 'gog_oauth_code', 'code': 'abc'}),
        ),
        throwsStateError,
      );
      expect(fixture.requested, isNull);
    }, skip: !bundled);
  });
}
