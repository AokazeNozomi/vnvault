import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/dlsite_worker.dart';
import 'package:vnvault_server/src/extensions/download_failure.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runner.dart';
import 'package:vnvault_server/src/extensions/secret_store.dart';
import 'package:vnvault_server/src/extensions/store_auth.dart';
import 'package:vnvault_server/src/extensions/store_sync.dart';
import 'package:vnvault_server/src/extensions/transport.dart';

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
  });
}
