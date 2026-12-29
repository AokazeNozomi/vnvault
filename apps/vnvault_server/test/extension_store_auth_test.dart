import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:serverpod/serverpod.dart' show Session;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/admin/commands.dart';
import 'package:vnvault_server/src/admin/operations.dart';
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
import 'package:vnvault_server/src/play/broker.dart';

import 'support/extension_fixtures.dart';
import 'support/test_folder.dart';

class _FakeAdminSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

class _ChunkedStderrDlsiteProcess implements Process {
  _ChunkedStderrDlsiteProcess(this._handler, {required this.stderrChunks});

  final Future<(int, Json)> Function(Json) _handler;
  final List<List<int>> stderrChunks;
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();
  final _stdinBytes = <int>[];
  final _stdinDone = Completer<void>();

  late final IOSink _stdin = _BytesSink(_stdinBytes, _stdinDone, () async {
    final (code, response) = await _handler(
      jsonDecode(utf8.decode(_stdinBytes)) as Json,
    );
    for (final chunk in stderrChunks) {
      _stderr.add(chunk);
    }
    await _stderr.close();
    _stdout.add(utf8.encode(jsonEncode(response)));
    await _stdout.close();
    if (!_exit.isCompleted) _exit.complete(code);
  });

  @override
  IOSink get stdin => _stdin;
  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => _stderr.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 12346;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(-9);
    return true;
  }
}

class _BytesSink implements IOSink {
  _BytesSink(this._bytes, this._done, this._onClose);
  final List<int> _bytes;
  final Completer<void> _done;
  final Future<void> Function() _onClose;

  @override
  void add(List<int> data) => _bytes.addAll(data);
  @override
  Future<void> close() async {
    await _onClose();
    if (!_done.isCompleted) _done.complete();
  }
  @override
  Future<void> get done => _done.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
      expect(jast, isA<JastLoginTokens>());
      final jastTokens = jast as JastLoginTokens;
      expect(jastTokens.accessToken, jwt);
      expect(jastTokens.refreshToken, isNull);
      expect(jastTokens.expiresAt.millisecondsSinceEpoch ~/ 1000, exp);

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

    test('DlsiteWorker parses bounded VNV_PROGRESS lines and ignores malformed stderr', () async {
      expect(
        DlsiteWorker.parseProgressLine('secret raw stderr', maxBytes: 1024),
        isNull,
      );
      expect(
        DlsiteWorker.parseProgressLine('VNV_PROGRESS {bad json', maxBytes: 1024),
        isNull,
      );
      expect(
        DlsiteWorker.parseProgressLine(
          'VNV_PROGRESS {"phase":"unknown","downloadedBytes":1}',
          maxBytes: 1024,
        ),
        isNull,
      );
      expect(
        DlsiteWorker.parseProgressLine(
          'VNV_PROGRESS {"phase":"downloading","downloadedBytes":2048}',
          maxBytes: 1024,
        ),
        isNull,
      );
      final parsed = DlsiteWorker.parseProgressLine(
        'VNV_PROGRESS {"phase":"downloading","downloadedBytes":512,"totalBytes":1024,"progress":0.5,"part":1,"parts":2}',
        maxBytes: 4096,
      );
      expect(parsed?.phase, DownloadPhase.downloading);
      expect(parsed?.downloadedBytes, 512);
      expect(parsed?.totalBytes, 1024);
      expect(parsed?.fraction, 0.5);
      expect(parsed?.part, 1);
      expect(parsed?.parts, 2);

      final extRoot = testFolder('vnv-dlsite-prog-');
      final fakeExe = File(p.join(extRoot.path, 'python'))
        ..writeAsStringSync('stub');
      final fakeScript = File(p.join(extRoot.path, 'worker.py'))
        ..writeAsStringSync('stub');
      final events = <DownloadProgress>[];
      final dlsite = DlsiteWorker(
        executable: fakeExe.path,
        scriptPath: fakeScript.path,
        maxBytes: 4096,
        startProcess: (exec, args, {required environment, required includeParentEnvironment}) async =>
            _ChunkedStderrDlsiteProcess(
              (req) async {
                final outDir = Directory(req['outputDir'] as String);
                final data = utf8.encode('archive-bytes');
                final digest = sha256.convert(data).toString();
                await File(p.join(outDir.path, digest)).writeAsBytes(data);
                return (0, {'ok': true, 'sha256': digest, 'bytes': data.length});
              },
              stderrChunks: [
                utf8.encode('ignored noise\n'),
                utf8.encode('VNV_PROGRESS {"phase":"downloading","down'),
                utf8.encode('loadedBytes":6,"totalBytes":13,"progress":0.46,"part":1,"parts":2}\n'),
                utf8.encode('VNV_PROGRESS ${'x' * 5000}\n'),
                utf8.encode('VNV_PROGRESS {"phase":"packing","downloadedBytes":13,"totalBytes":13,"progress":1.0}\r\n'),
                utf8.encode('VNV_PROGRESS {"phase":"verifying","downloadedBytes":13,"totalBytes":13,"progress":1.0}'),
              ],
            ),
      );
      final staged = await dlsite.download(
        cookies: const [],
        productId: 'RJ123456',
        standardOnly: true,
        stage: extRoot,
        onProgress: events.add,
      );
      expect(await staged.exists(), isTrue);
      expect(events.map((e) => e.phase).toList(), [
        DownloadPhase.downloading,
        DownloadPhase.packing,
        DownloadPhase.verifying,
      ]);
      expect(events.first.part, 1);
      expect(events.first.parts, 2);
      expect(events.first.downloadedBytes, 6);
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

    group('JAST 2FA and refresh_token lifecycle', () {
      String makeJwt(DateTime expiresAt) {
        final exp = expiresAt.millisecondsSinceEpoch ~/ 1000;
        return 'h.${base64Url.encode(utf8.encode(jsonEncode({'exp': exp}))).replaceAll('=', '')}.s';
      }

      const jastData = <String, dynamic>{
        'id': 'store-jast',
        'repository': 'bundled',
        'kind': 'store',
        'authHost': 'app.jaststore.com',
      };

      test('loginJast handles 200 with and without refresh_token and sends remember_me', () async {
        final fixture = FakeTransport();
        final now = DateTime.utc(2026, 12, 28, 2);
        final jwt = makeJwt(now.add(const Duration(hours: 1)));
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/customers/token',
          );
          expect(jsonDecode(body!), {
            'email': 'u@example.com',
            'password': 'pw',
            'remember_me': true,
          });
          return (
            statusCode: HttpStatus.ok,
            body: jsonEncode({'token': jwt, 'refresh_token': 'jast-rt-1'}),
          );
        };
        final withRefresh = await auth.loginJast('u@example.com', 'pw');
        expect(withRefresh, isA<JastLoginTokens>());
        expect((withRefresh as JastLoginTokens).accessToken, jwt);
        expect(withRefresh.refreshToken, 'jast-rt-1');

        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt, 'refresh_token': 'bad token'}),
        );
        final invalidRefresh = await auth.loginJast('u@example.com', 'pw');
        expect(invalidRefresh, isA<JastLoginTokens>());
        expect((invalidRefresh as JastLoginTokens).refreshToken, isNull);
      });

      test('loginJast handles 202 app challenge and email magic-link fallback', () async {
        final fixture = FakeTransport();
        final now = DateTime.utc(2026, 12, 28, 2);
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'upstream-secret-challenge',
            'methods': ['app'],
            'expiresIn': 9999,
          }),
        );
        final res = await auth.loginJast('u@example.com', 'pw');
        expect(res, isA<JastTwoFactorChallenge>());
        final challenge = res as JastTwoFactorChallenge;
        expect(challenge.state, isNot('upstream-secret-challenge'));
        expect(challenge.state, isNot(contains('upstream-secret')));
        expect(challenge.methods, ['app']);
        expect(challenge.expiresAt, now.add(const Duration(seconds: 600)));

        // Email + passkey 202 automatically initiates magic-link pairing via PATCH.
        final calls = <(Uri, String?)>[];
        fixture.routeStatus = (uri, body, _) async {
          calls.add((uri, fixture.lastMethod));
          if (uri.path == '/api/v2/shop/customers/token') {
            return (
              statusCode: HttpStatus.accepted,
              body: jsonEncode({
                'twoFactorRequired': true,
                'challenge': 'upstream-email-challenge',
                'methods': ['email', 'passkey'],
                'expiresIn': 300,
              }),
            );
          }
          expect(uri.pathSegments, ['api', 'v2', 'shop', 'send-link', 'u@example.com']);
          expect(fixture.lastMethod, 'PATCH');
          return (statusCode: HttpStatus.accepted, body: '');
        };
        final magic = await auth.loginJast('u@example.com', 'pw');
        expect(magic, isA<JastMagicLinkChallenge>());
        final magicChallenge = magic as JastMagicLinkChallenge;
        expect(magicChallenge.pairingNumber, inInclusiveRange(10, 99));
        expect(magicChallenge.expiresAt, now.add(const Duration(minutes: 15)));
        expect(calls.map((c) => c.$2), ['POST', 'PATCH']);

        // Unparseable methods fall back to ['email'] and trigger magic-link pairing.
        fixture.routeStatus = (uri, body, _) async {
          if (uri.path == '/api/v2/shop/customers/token') {
            return (
              statusCode: HttpStatus.accepted,
              body: jsonEncode({
                'twoFactorRequired': true,
                'challenge': 'upstream-secret-challenge',
                'methods': ['  ', 'bad\nmethod'],
                'expiresIn': 9999,
              }),
            );
          }
          expect(fixture.lastMethod, 'PATCH');
          return (statusCode: HttpStatus.accepted, body: '');
        };
        final fallbackMagic = await auth.loginJast('u@example.com', 'pw');
        expect(fallbackMagic, isA<JastMagicLinkChallenge>());

        // Invalid 202 payload without twoFactorRequired fails closed.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({'challenge': 'missing-flag'}),
        );
        await expectLater(
          auth.loginJast('u@example.com', 'pw'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.storeSessionExpired,
            ),
          ),
        );
      });

      test('verifyJastTwoFactor handles retries, attempt exhaustion, 410/429, TTL, accountId, replay and challenge cap', () async {
        final fixture = FakeTransport();
        var now = DateTime.utc(2026, 12, 28, 2);
        final jwt = makeJwt(now.add(const Duration(hours: 1)));
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        // Wrong code on 400, 401, 422 throws twoFactorInvalid, retry succeeds, replay throws twoFactorExpired.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-1',
            'methods': ['app', 'recovery'],
            'expiresIn': 120,
          }),
        );
        final ch1 =
            await auth.loginJast('u@example.com', 'pw', accountId: 'alt')
                as JastTwoFactorChallenge;
        expect(ch1.methods, ['app', 'recovery']);

        // Wrong accountId deletes the pending challenge and throws twoFactorExpired.
        final chWrong =
            await auth.loginJast('u@example.com', 'pw', accountId: 'alt')
                as JastTwoFactorChallenge;
        await expectLater(
          auth.verifyJastTwoFactor(
            chWrong.state,
            '123456',
            accountId: 'default',
          ),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );
        await expectLater(
          auth.verifyJastTwoFactor(chWrong.state, '123456', accountId: 'alt'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        for (final status in [400, 401, 422]) {
          fixture.routeStatus = (uri, body, _) async {
            expect(
              uri.toString(),
              'https://app.jaststore.com/api/v2/shop/two-factor/verify',
            );
            expect(jsonDecode(body!), {
              'challenge': 'ch-1',
              'code': '000000',
              'rememberMe': true,
            });
            return (statusCode: status, body: '{}');
          };
          await expectLater(
            auth.verifyJastTwoFactor(ch1.state, '000000', accountId: 'alt'),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.twoFactorInvalid,
              ),
            ),
          );
        }

        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt, 'refresh_token': 'jast-rt-verified'}),
        );
        final verified = await auth.verifyJastTwoFactor(
          ch1.state,
          '654321',
          accountId: 'alt',
        );
        expect(verified.accessToken, jwt);
        expect(verified.refreshToken, 'jast-rt-verified');
        expect(verified.email, 'u@example.com');

        // Replay after success throws twoFactorExpired.
        await expectLater(
          auth.verifyJastTwoFactor(ch1.state, '654321', accountId: 'alt'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // 5th failed attempt removes state and throws twoFactorExpired.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-5',
            'methods': ['app'],
          }),
        );
        final ch5 =
            await auth.loginJast('u@example.com', 'pw')
                as JastTwoFactorChallenge;
        fixture.routeStatus = (_, _, _) async =>
            (statusCode: HttpStatus.unprocessableEntity, body: '{}');
        for (var i = 0; i < 4; i++) {
          await expectLater(
            auth.verifyJastTwoFactor(ch5.state, 'bad'),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.twoFactorInvalid,
              ),
            ),
          );
        }
        await expectLater(
          auth.verifyJastTwoFactor(ch5.state, 'bad'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // 410 and 429 remove state and throw twoFactorExpired.
        for (final status in [410, 429]) {
          fixture.routeStatus = (_, _, _) async => (
            statusCode: HttpStatus.accepted,
            body: jsonEncode({
              'twoFactorRequired': true,
              'challenge': 'ch-$status',
              'methods': ['app'],
            }),
          );
          final ch =
              await auth.loginJast('u@example.com', 'pw')
                  as JastTwoFactorChallenge;
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: status, body: '{}');
          await expectLater(
            auth.verifyJastTwoFactor(ch.state, '123456'),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.twoFactorExpired,
              ),
            ),
          );
        }

        // TTL expiry throws twoFactorExpired.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-ttl',
            'methods': ['app'],
            'expiresIn': 30,
          }),
        );
        final chTtl =
            await auth.loginJast('u@example.com', 'pw')
                as JastTwoFactorChallenge;
        now = now.add(const Duration(seconds: 31));
        await expectLater(
          auth.verifyJastTwoFactor(chTtl.state, '123456'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // Pending challenge cap (64) throws StateError.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-cap',
            'methods': ['app'],
            'expiresIn': 600,
          }),
        );
        for (var i = 0; i < 64; i++) {
          await auth.loginJast('u@example.com', 'pw');
        }
        await expectLater(
          auth.loginJast('u@example.com', 'pw'),
          throwsStateError,
        );
      });

      test('refreshJastToken rotates, retains when absent, and maps 400/401 to storeSessionExpired', () async {
        final fixture = FakeTransport();
        final now = DateTime.utc(2026, 12, 28, 2);
        final jwt = makeJwt(now.add(const Duration(hours: 1)));
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/authentication-refresh',
          );
          expect(jsonDecode(body!), {'refresh_token': 'rt-old'});
          return (
            statusCode: HttpStatus.ok,
            body: jsonEncode({'token': jwt, 'refresh_token': 'rt-new'}),
          );
        };
        final rotated = await auth.refreshJastToken('rt-old');
        expect(rotated.accessToken, jwt);
        expect(rotated.refreshToken, 'rt-new');

        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt}),
        );
        final retained = await auth.refreshJastToken('rt-new');
        expect(retained.refreshToken, 'rt-new');

        for (final status in [400, 401]) {
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: status, body: '{}');
          await expectLater(
            auth.refreshJastToken('rt-new'),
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

      test('JastSessionCredential and JastTwoFactorExchange validate inputs strictly', () {
        const cred = JastSessionCredential(
          refreshToken: 'rt-1',
          email: 'u@example.com',
        );
        expect(cred.authType, 'oauth');
        expect(cred.accountHint, 'u@example.com');
        expect(cred.hasSession, isTrue);
        final parsed =
            StoreCredential.parse(jastData, cred.toStorageString(), const {})
                as JastSessionCredential;
        expect(parsed.refreshToken, 'rt-1');
        expect(parsed.email, 'u@example.com');

        expect(
          () => StoreCredential.parse(
            jastData,
            jsonEncode({'type': 'jast_session', 'refreshToken': 'bad token'}),
            const {},
          ),
          throwsFormatException,
        );
        expect(
          () => StoreCredential.parse(
            jastData,
            jsonEncode({
              'type': 'jast_session',
              'refreshToken': 'rt-1',
              'email': 123,
            }),
            const {},
          ),
          throwsFormatException,
        );
        expect(
          () => StoreCredential.parse(
            jastData,
            jsonEncode({
              'type': 'jast_session',
              'refreshToken': 'rt-1',
              'cookie': 'sid=1',
            }),
            const {},
          ),
          throwsFormatException,
        );

        final validExchange = tryParseStoreCredentialExchange(
          jastData,
          jsonEncode({
            'auth': 'jast_two_factor',
            'state': 'opaque-state',
            'code': '123456',
          }),
        );
        expect(validExchange, isA<JastTwoFactorExchange>());
        expect((validExchange as JastTwoFactorExchange).state, 'opaque-state');
        expect(validExchange.code, '123456');

        for (final bad in [
          {'auth': 'jast_two_factor', 'state': '', 'code': '123456'},
          {'auth': 'jast_two_factor', 'state': 's', 'code': ''},
          {'auth': 'jast_two_factor', 'state': 's' * 257, 'code': '123456'},
          {'auth': 'jast_two_factor', 'state': 's', 'code': '1' * 65},
          {'auth': 'jast_two_factor', 'state': 's\n', 'code': '123456'},
          {'auth': 'jast_two_factor', 'state': 's', 'code': '12\x0034'},
          {
            'auth': 'jast_two_factor',
            'state': 's',
            'code': '123456',
            'cookie': 'a=b',
          },
        ]) {
          expect(
            () => tryParseStoreCredentialExchange(jastData, jsonEncode(bad)),
            throwsFormatException,
            reason: jsonEncode(bad),
          );
        }
      });

      test('Extensions and AdminService preserve state on 2FA challenge and persist session token on verify', () async {
        final fixture = FakeTransport();
        final extRoot = testFolder('vnv-jast-2fa-');
        final now = DateTime.utc(2026, 12, 28, 2);
        final jwt1 = makeJwt(now.add(const Duration(hours: 1)));
        final jwt2 = makeJwt(now.add(const Duration(hours: 2)));
        final secretKey = SecretKey(List.filled(32, 13));
        final secrets = ExtensionSecretStore(
          root: extRoot,
          secretKey: secretKey,
        );
        final auth = StoreAuthClient(transport: fixture, clock: () => now);
        final manager = buildExtensions(
          root: extRoot,
          bundled: sources,
          worker: ExtensionWorker(''),
          transport: fixture,
          secretKey: secretKey,
          storeAuth: auth,
        );
        await manager.install('bundled', 'store-jast');

        // Seed an existing credential + session to prove 202 leaves them intact.
        await manager.setCredential(
          'store-jast',
          const JastSessionCredential(
            refreshToken: 'rt-initial',
            email: 'old@example.com',
          ).toStorageString(),
        );
        await secrets.writeSession(jastData, {
          'accessToken': jwt1,
          'refreshToken': 'rt-initial',
          'expiresAt': now.add(const Duration(hours: 1)).toIso8601String(),
        });
        Json jastEntry(Json cat) =>
            (cat['extensions'] as List<Json>).singleWhere(
              (r) => r['id'] == 'store-jast',
            );
        final beforeEntry = jastEntry(await manager.catalog());
        final approval = beforeEntry['approval'] as String;
        final revBefore = beforeEntry['revision'] as String;

        // Step 1 via AdminService returns twoFactorRequired/mode/state/methods.
        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/customers/token',
          );
          return (
            statusCode: HttpStatus.accepted,
            body: jsonEncode({
              'twoFactorRequired': true,
              'challenge': 'secret-upstream-challenge',
              'methods': ['app'],
              'expiresIn': 300,
            }),
          );
        };
        final admin = AdminService(
          libraryRoot: extRoot,
          inbox: null,
          extensions: manager,
          broker: HostBroker('[]'),
        );
        final step1Raw = await admin.executeCommand(
          _FakeAdminSession(),
          CredentialApprovedCommand(
            id: 'store-jast',
            credential: jsonEncode({
              'auth': 'jast_login',
              'email': 'new@example.com',
              'password': 'pw',
            }),
            expectedApproval: approval,
            expectedRevision: revBefore,
          ),
        );
        final step1 = jsonDecode(step1Raw) as Json;
        expect(step1['twoFactorRequired'], isTrue);
        expect(step1['mode'], 'code');
        expect(step1['methods'], ['app']);
        final state = step1['state'] as String;
        expect(state, isNot('secret-upstream-challenge'));

        // Nothing persisted, session intact, revision unchanged.
        final midEntry = jastEntry(await manager.catalog());
        expect(midEntry['revision'], revBefore);
        final midSecret =
            StoreCredential.parse(
                  jastData,
                  (await secrets.readCredential(jastData))!,
                  const {},
                )
                as JastSessionCredential;
        expect(midSecret.refreshToken, 'rt-initial');
        expect((await secrets.readSession(jastData))?['accessToken'], jwt1);

        // Step 2 with same expectedApproval/expectedRevision persists JastSessionCredential (no password) + .session.
        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/two-factor/verify',
          );
          return (
            statusCode: HttpStatus.ok,
            body: jsonEncode({'token': jwt2, 'refresh_token': 'rt-verified'}),
          );
        };
        final step2 = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_two_factor',
            'state': state,
            'code': '123456',
          }),
          expectedApproval: approval,
          expectedRevision: revBefore,
        );
        expect(step2, isEmpty);
        final rawSaved = (await secrets.readCredential(jastData))!;
        expect(rawSaved, isNot(contains('password')));
        final saved =
            StoreCredential.parse(jastData, rawSaved, const {})
                as JastSessionCredential;
        expect(saved.refreshToken, 'rt-verified');
        expect(saved.email, 'new@example.com');
        expect(await secrets.readSession(jastData), {
          'accessToken': jwt2,
          'refreshToken': 'rt-verified',
          'expiresAt': DateTime.fromMillisecondsSinceEpoch(
            (now.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000) *
                1000,
            isUtc: true,
          ).toIso8601String(),
        });

        // Step 2 without refresh_token throws FormatException and preserves existing state.
        fixture.routeStatus = (uri, body, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-no-rt',
            'methods': ['app'],
          }),
        );
        final noRtStep1 = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_login',
            'email': 'no-rt@example.com',
            'password': 'pw',
          }),
          expectedApproval: approval,
          expectedRevision: jastEntry(await manager.catalog())['revision']
              as String,
        );
        final revBeforeNoRt =
            jastEntry(await manager.catalog())['revision'] as String;
        fixture.routeStatus = (uri, body, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt2}),
        );
        await expectLater(
          manager.setCredential(
            'store-jast',
            jsonEncode({
              'auth': 'jast_two_factor',
              'state': noRtStep1['state'],
              'code': '123456',
            }),
            expectedApproval: approval,
            expectedRevision: revBeforeNoRt,
          ),
          throwsFormatException,
        );
        expect(
          jastEntry(await manager.catalog())['revision'],
          revBeforeNoRt,
        );
        final keptAfterNoRt =
            StoreCredential.parse(
                  jastData,
                  (await secrets.readCredential(jastData))!,
                  const {},
                )
                as JastSessionCredential;
        expect(keptAfterNoRt.refreshToken, 'rt-verified');

        // Step 1 HTTP 200 with refresh_token stores JastSessionCredential (no password on disk).
        final revForDirect =
            jastEntry(await manager.catalog())['revision'] as String;
        fixture.routeStatus = (uri, body, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt1, 'refresh_token': 'rt-direct-200'}),
        );
        expect(
          await manager.setCredential(
            'store-jast',
            jsonEncode({
              'auth': 'jast_login',
              'email': 'direct@example.com',
              'password': 'secret-password-value',
            }),
            expectedApproval: approval,
            expectedRevision: revForDirect,
          ),
          isEmpty,
        );
        final rawDirect = (await secrets.readCredential(jastData))!;
        expect(rawDirect, isNot(contains('secret-password-value')));
        final savedDirect =
            StoreCredential.parse(jastData, rawDirect, const {})
                as JastSessionCredential;
        expect(savedDirect.refreshToken, 'rt-direct-200');
        expect(savedDirect.email, 'direct@example.com');
        expect((await secrets.readSession(jastData))?['accessToken'], jwt1);

        // Step 1 HTTP 200 without refresh_token falls back to JastLoginCredential.
        final revForLegacy =
            jastEntry(await manager.catalog())['revision'] as String;
        fixture.routeStatus = (uri, body, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt2}),
        );
        expect(
          await manager.setCredential(
            'store-jast',
            jsonEncode({
              'auth': 'jast_login',
              'email': 'legacy@example.com',
              'password': 'legacy-password',
            }),
            expectedApproval: approval,
            expectedRevision: revForLegacy,
          ),
          isEmpty,
        );
        final savedLegacy =
            StoreCredential.parse(
                  jastData,
                  (await secrets.readCredential(jastData))!,
                  const {},
                )
                as JastLoginCredential;
        expect(savedLegacy.email, 'legacy@example.com');
        expect(savedLegacy.password, 'legacy-password');
        expect((await secrets.readSession(jastData))?['accessToken'], jwt2);
      }, skip: !bundled);

      test('StoreSessionManager refreshes JastSessionCredential and handles legacy 202', () async {
        final extRoot = testFolder('vnv-jast-sess-');
        final secrets = ExtensionSecretStore(
          root: extRoot,
          secretKey: SecretKey(List.filled(32, 15)),
        );
        final fixture = FakeTransport();
        final now = DateTime.utc(2026, 12, 28, 2);
        final jwt1 = makeJwt(now.add(const Duration(hours: 1)));
        final jwt2 = makeJwt(now.add(const Duration(hours: 2)));
        final auth = StoreAuthClient(transport: fixture, clock: () => now);
        final sessions = StoreSessionManager(
          secrets: secrets,
          storeAuth: auth,
          clock: () => now,
        );

        const initial = JastSessionCredential(
          refreshToken: 'rt-1',
          email: 'u@example.com',
        );
        expect(sessions.isRefreshable(initial), isTrue);
        await secrets.writeCredential(jastData, initial.toStorageString());

        // Non-rotated refresh keeps .secret unchanged.
        final digestBefore = sha256
            .convert(await secrets.secretFile('store-jast').readAsBytes())
            .toString();
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt1}),
        );
        expect(
          await sessions.resolveBearerToken(
            jastData,
            initial,
            accountId: defaultStoreAccountId,
            forceRefresh: true,
          ),
          jwt1,
        );
        expect(
          sha256
              .convert(await secrets.secretFile('store-jast').readAsBytes())
              .toString(),
          digestBefore,
        );

        // Rotated refresh updates .secret with preserveSession: true.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt2, 'refresh_token': 'rt-2'}),
        );
        expect(
          await sessions.resolveBearerToken(
            jastData,
            initial,
            accountId: defaultStoreAccountId,
            forceRefresh: true,
          ),
          jwt2,
        );
        final rotated =
            StoreCredential.parse(
                  jastData,
                  (await secrets.readCredential(jastData))!,
                  const {},
                )
                as JastSessionCredential;
        expect(rotated.refreshToken, 'rt-2');
        expect((await secrets.readSession(jastData))?['accessToken'], jwt2);

        // Repeated legacy JastLoginCredential refreshes hitting 202 throw
        // storeSessionExpired without sending magic-link emails or consuming challenge slots.
        var sendLinkCalls = 0;
        fixture.routeStatus = (uri, _, _) async {
          if (uri.path.contains('send-link')) sendLinkCalls++;
          return (
            statusCode: HttpStatus.accepted,
            body: jsonEncode({
              'twoFactorRequired': true,
              'challenge': 'ch-202',
              'methods': ['email', 'passkey'],
            }),
          );
        };
        for (var i = 0; i < 70; i++) {
          await expectLater(
            sessions.resolveBearerToken(
              jastData,
              const JastLoginCredential(email: 'u@example.com', password: 'pw'),
              accountId: defaultStoreAccountId,
              forceRefresh: true,
            ),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.storeSessionExpired,
              ),
            ),
          );
        }
        expect(sendLinkCalls, 0);
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.accepted,
          body: jsonEncode({
            'twoFactorRequired': true,
            'challenge': 'ch-202',
            'methods': ['app'],
          }),
        );
        final interactive = await auth.loginJast('u@example.com', 'pw');
        expect(interactive, isA<JastTwoFactorChallenge>());
      });

      test('jastPairingNumber matches unsigned big-endian uint32 SHA-256 prefix', () {
        // sha256('a') starts with 0xCA978112 (>= 0x80) -> uint32 3398926610 -> 10 + 20 = 30.
        expect(StoreAuthClient.jastPairingNumber('a'), 30);
        // sha256('b') starts with 0x3E23E816 (< 0x80) -> uint32 1042540566 -> 10 + 6 = 16.
        expect(StoreAuthClient.jastPairingNumber('b'), 16);
      });

      test('startJastMagicLink sends PATCH merge-patch+json, encodes URI segment, maps errors and caps at 64', () async {
        final fixture = FakeTransport();
        final now = DateTime.utc(2026, 12, 28, 3);
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        String? capturedSecret;
        fixture.routeStatus = (uri, body, _) async {
          expect(fixture.lastMethod, 'PATCH');
          expect(
            fixture.lastContentType?.mimeType,
            'application/merge-patch+json',
          );
          expect(uri.scheme, 'https');
          expect(uri.host, 'app.jaststore.com');
          expect(uri.pathSegments, [
            'api',
            'v2',
            'shop',
            'send-link',
            'a+b@example.com',
          ]);
          expect(uri.toString(), isNot(contains('%25')));
          final decoded = jsonDecode(body!) as Json;
          expect(decoded['email'], 'a+b@example.com');
          expect(decoded['localeCode'], 'en_US');
          expect(decoded['rememberMe'], isTrue);
          capturedSecret = decoded['pairingSecret'] as String;
          expect(capturedSecret, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
          return (statusCode: HttpStatus.accepted, body: '');
        };

        final ch = await auth.startJastMagicLink('a+b@example.com');
        expect(ch.state, isNot(capturedSecret));
        expect(ch.state, isNot(contains(capturedSecret!)));
        expect(
          ch.pairingNumber,
          StoreAuthClient.jastPairingNumber(capturedSecret!),
        );
        expect(ch.expiresAt, now.add(const Duration(minutes: 15)));

        fixture.routeStatus = (_, _, _) async =>
            (statusCode: HttpStatus.tooManyRequests, body: '');
        await expectLater(
          auth.startJastMagicLink('a@example.com'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        for (final status in [400, 401, 404, 422]) {
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: status, body: '');
          await expectLater(
            auth.startJastMagicLink('a@example.com'),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.storeSessionExpired,
              ),
            ),
          );
        }

        // Already have 1 pending entry; add 63 more to reach 64 cap.
        fixture.routeStatus = (_, _, _) async =>
            (statusCode: HttpStatus.accepted, body: '');
        for (var i = 0; i < 63; i++) {
          await auth.startJastMagicLink('u$i@example.com');
        }
        await expectLater(
          auth.startJastMagicLink('overflow@example.com'),
          throwsStateError,
        );
      });

      test('pollJastMagicLink handles pending, approved, replay, declined, two_factor transition, wrong accountId, HTTP errors and TTL', () async {
        final fixture = FakeTransport();
        var now = DateTime.utc(2026, 12, 28, 3);
        final jwt = makeJwt(now.add(const Duration(hours: 1)));
        final auth = StoreAuthClient(transport: fixture, clock: () => now);

        Future<JastMagicLinkChallenge> start({
          String email = 'u@example.com',
          String accountId = defaultStoreAccountId,
        }) async {
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: HttpStatus.accepted, body: '');
          return auth.startJastMagicLink(email, accountId: accountId);
        }

        // Pending keeps state alive.
        final pendingCh = await start();
        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/magic-link/poll',
          );
          expect(fixture.lastMethod, 'POST');
          final decoded = jsonDecode(body!) as Json;
          expect(decoded['localeCode'], 'en_US');
          expect(decoded['pairingSecret'], isA<String>());
          return (
            statusCode: HttpStatus.ok,
            body: jsonEncode({'status': 'pending'}),
          );
        };
        final p1 = await auth.pollJastMagicLink(pendingCh.state);
        expect(p1, isA<JastMagicLinkPending>());
        expect((p1 as JastMagicLinkPending).state, pendingCh.state);
        expect(p1.pairingNumber, pendingCh.pairingNumber);

        // Approved consumes state; replay throws twoFactorExpired.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({
            'token': jwt,
            'customer': '/api/v2/shop/customers/1',
            'refresh_token': 'jast-rt-ml',
          }),
        );
        final approved = await auth.pollJastMagicLink(pendingCh.state);
        expect(approved, isA<JastMagicLinkApproved>());
        final ok = approved as JastMagicLinkApproved;
        expect(ok.accessToken, jwt);
        expect(ok.refreshToken, 'jast-rt-ml');
        expect(ok.email, 'u@example.com');
        await expectLater(
          auth.pollJastMagicLink(pendingCh.state),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // Declined deletes state -> twoFactorExpired.
        final declinedCh = await start();
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'status': 'declined'}),
        );
        await expectLater(
          auth.pollJastMagicLink(declinedCh.state),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // two_factor transition with ['app'] deletes magic-link state and registers working TOTP challenge.
        final tfCh = await start(accountId: 'alt');
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({
            'status': 'two_factor',
            'challenge': 'tf-upstream-ch',
            'methods': ['app'],
            'expiresIn': 120,
          }),
        );
        final tfRes =
            await auth.pollJastMagicLink(tfCh.state, accountId: 'alt')
                as JastMagicLinkTwoFactor;
        expect(tfRes.methods, ['app']);
        expect(tfRes.state, isNot('tf-upstream-ch'));
        expect(tfRes.expiresAt, now.add(const Duration(seconds: 120)));
        // Original magic-link state is gone.
        await expectLater(
          auth.pollJastMagicLink(tfCh.state, accountId: 'alt'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );
        // New TOTP state works with verifyJastTwoFactor.
        fixture.routeStatus = (uri, body, _) async {
          expect(
            uri.toString(),
            'https://app.jaststore.com/api/v2/shop/two-factor/verify',
          );
          expect(jsonDecode(body!)['challenge'], 'tf-upstream-ch');
          return (
            statusCode: HttpStatus.ok,
            body: jsonEncode({'token': jwt, 'refresh_token': 'rt-after-ml-tf'}),
          );
        };
        final verified = await auth.verifyJastTwoFactor(
          tfRes.state,
          '123456',
          accountId: 'alt',
        );
        expect(verified.refreshToken, 'rt-after-ml-tf');
        expect(verified.email, 'u@example.com');

        // two_factor with non-app/recovery methods fails closed.
        final badTfCh = await start();
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({
            'status': 'two_factor',
            'challenge': 'ch-bad-tf',
            'methods': ['email'],
          }),
        );
        await expectLater(
          auth.pollJastMagicLink(badTfCh.state),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.storeSessionExpired,
            ),
          ),
        );

        // Wrong accountId deletes state and throws twoFactorExpired.
        final wrongAcctCh = await start(accountId: 'alt');
        await expectLater(
          auth.pollJastMagicLink(wrongAcctCh.state, accountId: 'default'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );
        await expectLater(
          auth.pollJastMagicLink(wrongAcctCh.state, accountId: 'alt'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );

        // HTTP 410/429 remove state -> twoFactorExpired; 400/401 -> storeSessionExpired.
        for (final status in [410, 429]) {
          final ch = await start();
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: status, body: '{}');
          await expectLater(
            auth.pollJastMagicLink(ch.state),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.twoFactorExpired,
              ),
            ),
          );
        }
        for (final status in [400, 401]) {
          final ch = await start();
          fixture.routeStatus = (_, _, _) async =>
              (statusCode: status, body: '{}');
          await expectLater(
            auth.pollJastMagicLink(ch.state),
            throwsA(
              isA<DownloadFailureException>().having(
                (e) => e.reason,
                'reason',
                DownloadFailureReason.storeSessionExpired,
              ),
            ),
          );
        }

        // TTL expiry (15m) throws twoFactorExpired.
        final ttlCh = await start();
        now = now.add(const Duration(minutes: 15, seconds: 1));
        await expectLater(
          auth.pollJastMagicLink(ttlCh.state),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.twoFactorExpired,
            ),
          ),
        );
      });

      test('loginJast rejects passkey-only 202 and skips send-link when allowTwoFactor is false', () async {
        final fixture = FakeTransport();
        final auth = StoreAuthClient(transport: fixture);
        var sendLinkCalls = 0;

        fixture.routeStatus = (uri, _, _) async {
          if (uri.path.contains('send-link')) sendLinkCalls++;
          return (
            statusCode: HttpStatus.accepted,
            body: jsonEncode({
              'twoFactorRequired': true,
              'challenge': 'pk-ch',
              'methods': ['passkey'],
            }),
          );
        };
        await expectLater(
          auth.loginJast('u@example.com', 'pw'),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.storeSessionExpired,
            ),
          ),
        );

        fixture.routeStatus = (uri, _, _) async {
          if (uri.path.contains('send-link')) sendLinkCalls++;
          return (
            statusCode: HttpStatus.accepted,
            body: jsonEncode({
              'twoFactorRequired': true,
              'challenge': 'em-ch',
              'methods': ['email', 'passkey'],
            }),
          );
        };
        await expectLater(
          auth.loginJast('u@example.com', 'pw', allowTwoFactor: false),
          throwsA(
            isA<DownloadFailureException>().having(
              (e) => e.reason,
              'reason',
              DownloadFailureReason.storeSessionExpired,
            ),
          ),
        );
        expect(sendLinkCalls, 0);
      });

      test('JastMagicLinkStartExchange and JastMagicLinkPollExchange validate inputs strictly', () {
        final validStart = tryParseStoreCredentialExchange(
          jastData,
          jsonEncode({
            'auth': 'jast_magic_link_start',
            'email': '  user@example.com  ',
          }),
        );
        expect(validStart, isA<JastMagicLinkStartExchange>());
        expect(
          (validStart as JastMagicLinkStartExchange).email,
          'user@example.com',
        );

        final validPoll = tryParseStoreCredentialExchange(
          jastData,
          jsonEncode({
            'auth': 'jast_magic_link_poll',
            'state': 'opaque-ml-state',
          }),
        );
        expect(validPoll, isA<JastMagicLinkPollExchange>());
        expect(
          (validPoll as JastMagicLinkPollExchange).state,
          'opaque-ml-state',
        );

        for (final bad in [
          {'auth': 'jast_magic_link_start', 'email': ''},
          {'auth': 'jast_magic_link_start', 'email': 'not-an-email'},
          {'auth': 'jast_magic_link_start', 'email': '${'a' * 250}@b.com'},
          {'auth': 'jast_magic_link_start', 'email': 'a@b.com\n'},
          {'auth': 'jast_magic_link_start', 'email': 'a\x00@b.com'},
          {
            'auth': 'jast_magic_link_start',
            'email': 'a@b.com',
            'cookie': 'a=b',
          },
          {'auth': 'jast_magic_link_poll', 'state': ''},
          {'auth': 'jast_magic_link_poll', 'state': 's' * 257},
          {'auth': 'jast_magic_link_poll', 'state': 's\n'},
          {'auth': 'jast_magic_link_poll', 'state': 's\x00'},
          {'auth': 'jast_magic_link_poll', 'state': 's', 'cookie': 'a=b'},
        ]) {
          expect(
            () => tryParseStoreCredentialExchange(jastData, jsonEncode(bad)),
            throwsFormatException,
            reason: jsonEncode(bad),
          );
        }
      });

      test('Extensions.setCredential magic-link flow preserves state until approved and handles two_factor transition', () async {
        final fixture = FakeTransport();
        final extRoot = testFolder('vnv-jast-ml-');
        final now = DateTime.utc(2026, 12, 28, 3);
        final jwt1 = makeJwt(now.add(const Duration(hours: 1)));
        final jwt2 = makeJwt(now.add(const Duration(hours: 2)));
        final secretKey = SecretKey(List.filled(32, 17));
        final secrets = ExtensionSecretStore(
          root: extRoot,
          secretKey: secretKey,
        );
        final auth = StoreAuthClient(transport: fixture, clock: () => now);
        final manager = buildExtensions(
          root: extRoot,
          bundled: sources,
          worker: ExtensionWorker(''),
          transport: fixture,
          secretKey: secretKey,
          storeAuth: auth,
        );
        await manager.install('bundled', 'store-jast');

        await manager.setCredential(
          'store-jast',
          const JastSessionCredential(
            refreshToken: 'rt-initial',
            email: 'old@example.com',
          ).toStorageString(),
        );
        await secrets.writeSession(jastData, {
          'accessToken': jwt1,
          'refreshToken': 'rt-initial',
          'expiresAt': now.add(const Duration(hours: 1)).toIso8601String(),
        });
        Json jastEntry(Json cat) =>
            (cat['extensions'] as List<Json>).singleWhere(
              (r) => r['id'] == 'store-jast',
            );
        final revBefore =
            jastEntry(await manager.catalog())['revision'] as String;

        // Start returns mode: 'magic_link' without touching disk.
        fixture.routeStatus = (uri, _, _) async {
          expect(fixture.lastMethod, 'PATCH');
          return (statusCode: HttpStatus.accepted, body: '');
        };
        final startRes = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_magic_link_start',
            'email': 'new@example.com',
          }),
        );
        expect(startRes['twoFactorRequired'], isTrue);
        expect(startRes['mode'], 'magic_link');
        expect(startRes['pairingNumber'], isA<int>());
        expect(startRes['methods'], ['email']);
        final mlState = startRes['state'] as String;
        expect(
          jastEntry(await manager.catalog())['revision'],
          revBefore,
        );
        expect(
          (StoreCredential.parse(
                    jastData,
                    (await secrets.readCredential(jastData))!,
                    const {},
                  )
                  as JastSessionCredential)
              .refreshToken,
          'rt-initial',
        );
        expect((await secrets.readSession(jastData))?['accessToken'], jwt1);

        // Pending leaves disk untouched.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'status': 'pending'}),
        );
        final pendingRes = await manager.setCredential(
          'store-jast',
          jsonEncode({'auth': 'jast_magic_link_poll', 'state': mlState}),
        );
        expect(pendingRes['twoFactorRequired'], isTrue);
        expect(pendingRes['mode'], 'magic_link');
        expect(pendingRes['pending'], isTrue);
        expect(pendingRes['state'], mlState);
        expect(pendingRes['pairingNumber'], startRes['pairingNumber']);
        expect(
          jastEntry(await manager.catalog())['revision'],
          revBefore,
        );

        // Approved persists password-free JastSessionCredential + .session.
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt2, 'refresh_token': 'rt-ml-approved'}),
        );
        expect(
          await manager.setCredential(
            'store-jast',
            jsonEncode({'auth': 'jast_magic_link_poll', 'state': mlState}),
          ),
          isEmpty,
        );
        final rawSaved = (await secrets.readCredential(jastData))!;
        expect(rawSaved, isNot(contains('password')));
        final saved =
            StoreCredential.parse(jastData, rawSaved, const {})
                as JastSessionCredential;
        expect(saved.refreshToken, 'rt-ml-approved');
        expect(saved.email, 'new@example.com');
        expect((await secrets.readSession(jastData))?['accessToken'], jwt2);

        // two_factor transition returns mode: 'code' without writing.
        final revAfterApproved =
            jastEntry(await manager.catalog())['revision'] as String;
        fixture.routeStatus = (_, _, _) async =>
            (statusCode: HttpStatus.accepted, body: '');
        final start2 = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_magic_link_start',
            'email': 'tf@example.com',
          }),
        );
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({
            'status': 'two_factor',
            'challenge': 'ch-from-ml',
            'methods': ['app'],
          }),
        );
        final tfTransition = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_magic_link_poll',
            'state': start2['state'],
          }),
        );
        expect(tfTransition['twoFactorRequired'], isTrue);
        expect(tfTransition['mode'], 'code');
        expect(tfTransition['methods'], ['app']);
        expect(tfTransition['state'], isNot('ch-from-ml'));
        expect(
          jastEntry(await manager.catalog())['revision'],
          revAfterApproved,
        );

        // JastMagicLinkApproved without refresh_token throws FormatException and preserves state.
        fixture.routeStatus = (_, _, _) async =>
            (statusCode: HttpStatus.accepted, body: '');
        final noRtStart = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_magic_link_start',
            'email': 'nort@example.com',
          }),
        );
        fixture.routeStatus = (_, _, _) async => (
          statusCode: HttpStatus.ok,
          body: jsonEncode({'token': jwt2}),
        );
        await expectLater(
          manager.setCredential(
            'store-jast',
            jsonEncode({
              'auth': 'jast_magic_link_poll',
              'state': noRtStart['state'],
            }),
          ),
          throwsFormatException,
        );
        expect(
          jastEntry(await manager.catalog())['revision'],
          revAfterApproved,
        );
        expect(
          (StoreCredential.parse(
                    jastData,
                    (await secrets.readCredential(jastData))!,
                    const {},
                  )
                  as JastSessionCredential)
              .refreshToken,
          'rt-ml-approved',
        );

        // JastLoginExchange hitting HTTP 202 with methods: ['email'] returns mode: 'magic_link' without writing.
        fixture.routeStatus = (uri, _, _) async {
          if (uri.path == '/api/v2/shop/customers/token') {
            return (
              statusCode: HttpStatus.accepted,
              body: jsonEncode({
                'twoFactorRequired': true,
                'challenge': 'ch-login-email',
                'methods': ['email'],
              }),
            );
          }
          expect(fixture.lastMethod, 'PATCH');
          return (statusCode: HttpStatus.accepted, body: '');
        };
        final loginMl = await manager.setCredential(
          'store-jast',
          jsonEncode({
            'auth': 'jast_login',
            'email': 'emailonly@example.com',
            'password': 'pw',
          }),
        );
        expect(loginMl['twoFactorRequired'], isTrue);
        expect(loginMl['mode'], 'magic_link');
        expect(loginMl['pairingNumber'], inInclusiveRange(10, 99));
        expect(loginMl['methods'], ['email']);
        expect(
          jastEntry(await manager.catalog())['revision'],
          revAfterApproved,
        );
        expect(
          (StoreCredential.parse(
                    jastData,
                    (await secrets.readCredential(jastData))!,
                    const {},
                  )
                  as JastSessionCredential)
              .refreshToken,
          'rt-ml-approved',
        );
      }, skip: !bundled);

      test('ProviderTransport.readWithStatus rejects unsupported HTTP methods', () async {
        final transport = ProviderTransport();
        for (final bad in ['DELETE', 'PUT', 'patch']) {
          await expectLater(
            transport.readWithStatus(
              Uri.https('example.com', '/'),
              acceptedStatuses: const {HttpStatus.ok},
              method: bad,
            ),
            throwsArgumentError,
          );
        }
      });
    });
  });
}
