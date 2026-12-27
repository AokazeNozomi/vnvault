import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_server/src/admin/inbox.dart';
import 'package:vnvault_server/src/extensions/account_registry.dart';
import 'package:vnvault_server/src/extensions/dlsite_worker.dart';
import 'package:vnvault_server/src/extensions/download_failure.dart';
import 'package:vnvault_server/src/extensions/extension_locks.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/manifest.dart';
import 'package:vnvault_server/src/extensions/runner.dart';
import 'package:vnvault_server/src/extensions/secret_store.dart';
import 'package:vnvault_server/src/extensions/steam_credential.dart';
import 'package:vnvault_server/src/extensions/steam_depot.dart';
import 'package:vnvault_server/src/extensions/store_account.dart';
import 'package:vnvault_server/src/extensions/store_auth.dart';
import 'package:vnvault_server/src/extensions/store_catalog_cache.dart';
import 'package:vnvault_server/src/extensions/store_credential.dart';
import 'package:vnvault_server/src/extensions/store_policy.dart';
import 'package:vnvault_server/src/extensions/store_sync.dart';
import 'package:vnvault_server/src/extensions/transport.dart';

class _Fixture extends ProviderTransport {
  String? auth;
  Uri? requested;
  String? lastBody;
  ContentType? lastContentType;
  Uri? resolved;
  String? resolveAuthorization;
  String signedUrl = 'https://api.example.com/package?opaque=signature';
  Future<String> Function(Uri, String?)? route;
  Future<String> Function(Uri, String?, String?)? routeWithAuth;

  @override
  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) async {
    auth = authorization;
    requested = uri;
    lastBody = body;
    lastContentType = contentType;
    if (routeWithAuth != null) {
      return await routeWithAuth!(uri, body, authorization);
    }
    return await route?.call(uri, body) ?? 'hello';
  }

  @override
  Future<Uri> resolveDownload(Uri uri, {required String authorization}) async {
    resolved = uri;
    resolveAuthorization = authorization;
    return Uri.parse(signedUrl);
  }

  @override
  Future<File> download(
    Uri uri,
    String? expectedHash,
    Directory stage, {
    String? authorization,
    bool Function()? cancelled,
  }) async {
    auth = authorization;
    requested = uri;
    return File(p.join(stage.path, expectedHash ?? '0' * 64));
  }
}

class _SinkConsumer implements StreamConsumer<List<int>> {
  _SinkConsumer(this.buffer);
  final List<int> buffer;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      buffer.addAll(chunk);
    }
  }

  @override
  Future<void> close() async {}
}

class _FakeProcess implements Process {
  _FakeProcess(
    List<int> stdinBuffer, {
    int? exitCodeValue,
    Future<int>? exitCodeFuture,
    this.stderrText = '',
  }) : stdin = IOSink(_SinkConsumer(stdinBuffer)),
       _completer = exitCodeValue == null ? Completer<int>() : null,
       _exitCodeFuture = exitCodeFuture ?? Future.value(exitCodeValue ?? 0);

  @override
  final IOSink stdin;
  final String stderrText;
  final Completer<int>? _completer;
  final Future<int> _exitCodeFuture;
  bool killed = false;

  @override
  Future<int> get exitCode => _completer?.future ?? _exitCodeFuture;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => stderrText.isEmpty
      ? const Stream.empty()
      : Stream.value(utf8.encode(stderrText));

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete(-9);
    }
    return true;
  }

  @override
  int get pid => 0;
}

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
        final live = StoreAccount.parse(data, 'session-token', {
          'cdn.example.org',
        });
        expect(
          policy.canMirrorFor(
            standardOnly: true,
            hasSteamDepot: false,
            account: live,
          ),
          isTrue,
          reason: '$id live session',
        );
        expect(
          () => StoreAccount.parse(data, jsonEncode({'cookie': 'sid=abc'}), {
            'cdn.example.org',
          }),
          throwsFormatException,
        );
      }
      final dlsite = BundledStorePolicy.all['store-dlsite']!;
      final dlsiteLogin = StoreAccount.parse(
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
          account: dlsiteLogin,
        ),
        isFalse,
      );
      expect(
        dlsite.canMirrorFor(
          standardOnly: true,
          hasSteamDepot: false,
          hasDlsiteWorker: true,
          account: dlsiteLogin,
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
    final extTemp = await Directory.systemTemp.createTemp('vnv-cache-policy-');
    addTearDown(() => extTemp.delete(recursive: true));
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
  final worker = ExtensionWorker(
    Platform.environment['EXTENSION_WORKER'] ?? '',
  );
  final linux = Platform.isLinux && File(worker.executable).existsSync();
  final sources = Directory(
    Platform.environment['EXTENSION_BUNDLED'] ?? '../../extensions',
  );
  final bundled = File(p.join(sources.path, 'index.json')).existsSync();
  late Directory temp;
  late _Fixture http;
  late Extensions registry;
  late Directory root;
  final key = SecretKey(List<int>.generate(32, (i) => i));
  const id = 'metadata-test';
  const host = 'api.example.com';
  const trusted = 'https://plugins.example.org/index.json';

  Extensions build(Directory bundle, {bool standardOnly = true}) => Extensions(
    root: root,
    bundled: bundle,
    worker: worker,
    standardOnly: standardOnly,
    transport: http,
    secretKey: key,
    allowedHosts: {host},
    repositories: {trusted},
  );

  Future<File> fakePackage({
    String script = '()=>({ok:true})',
    bool isAdult = false,
  }) async {
    final scripts = await Directory(p.join(temp.path, 'sources')).create();
    final source = await File(p.join(scripts.path, '$id.js'))
        .writeAsString(script);
    await File(p.join(temp.path, 'index.json')).writeAsString(
      jsonEncode({
        'schema': 1,
        'extensions': [
          {
            'id': id,
            'name': 'Test',
            'version': '1.0.0',
            'kind': 'metadata',
            'isAdult': isAdult,
            'hosts': [host],
            'authHost': host,
            'sha256': sha256.convert(utf8.encode(script)).toString(),
          },
        ],
      }),
    );
    return source;
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('extension-test-');
    root = Directory(p.join(temp.path, 'state'));
    http = _Fixture();
    registry = build(temp);
  });
  tearDown(() async => temp.delete(recursive: true));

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
        () => ProviderTransport.allow(Uri.parse(url), {host, '127.0.0.1'}),
        throwsFormatException,
      );
    }
    ProviderTransport.allow(Uri.parse('https://$host/path'), {host});
  });

  test('invalid digest, path traversal and untrusted repositories fail before installation', () async {
    final source = await fakePackage();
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

  test('adult entries are unavailable after a policy change', () async {
    await fakePackage(isAdult: true);
    await build(temp, standardOnly: false).install('bundled', id);
    expect((await registry.repository('bundled'))['extensions'], isEmpty);
    expect((await registry.catalog())['extensions'], isEmpty);
    await expectLater(registry.invoke(id, 'details', {}), throwsStateError);
    await registry.configure(id, 'remove');
  });

  test(
    'review binds both script bytes and manifest permissions before fetching',
    () async {
      await fakePackage();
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
      await fakePackage(script: '()=>({different:true})');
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
      await fakePackage();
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
      await fakePackage();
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
    await fakePackage();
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
    await fakePackage();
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

  test('gzip dumps are bounded after decompression', () async {
    final text = 'x' * 16000;
    Stream<List<int>> decode(int limit) => ProviderTransport.inflateDump(
      Stream.value(gzip.encode(utf8.encode(text))),
      limit,
    );
    expect(await decode(16000).transform(utf8.decoder).join(), text);
    await expectLater(decode(15999).drain<void>(), throwsStateError);
  });

  final digest = sha256.convert([1, 2, 3]).toString();
  Json approved(String id, {bool adult = false, bool direct = false}) => {
    'id': id,
    'title': 'Approved $id',
    'isAdult': adult,
    'sha256': digest,
    if (direct)
      'uploadId': '234'
    else
      'url': 'https://$host/game?signed=hidden',
  };

  test(
    'linked account credentials have a single reviewed file per ID',
    () async {
      final manager = build(sources);
      for (final store in ['store-gog', 'store-itch']) {
        await manager.install('bundled', store);
        for (final bad in [
          [approved('1'), approved('1')],
          [
            {...approved('1'), 'sha256': 'bad'},
          ],
          [
            {...approved('1'), 'title': ''},
          ],
          [
            {...approved('1'), 'url': 'https://unknown.example.org/game'},
          ],
          [approved('1', direct: true)],
          {
            'token': 'leaked secret',
            'purchases': [approved('1')],
          },
          {
            'token': 'hidden',
            'purchases': [approved('not-numeric')],
          },
          {
            'token': 'hidden',
            'purchases': [
              {...approved('1'), 'uploadId': '4'},
            ],
          },
          if (store == 'store-gog')
            {
              'token': 'hidden',
              'purchases': [approved('1', direct: true)],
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
          () => StoreAccount.parse(storeData, jsonEncode(bad), {host}),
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

      final itchOAuth = StoreAccount.parse(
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
      expect(itchOAuth.credential, isA<ItchOAuthCredential>());
      expect(itchOAuth.credential.authType, 'oauth');
      expect(
        BundledStorePolicy.all['store-itch']!.canListUploadsFor(
          {'version': '1.2.0'},
          itchOAuth,
        ),
        isTrue,
      );

      final gogOAuth = StoreAccount.parse(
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
      expect(gogOAuth.credential, isA<GogOAuthCredential>());
      expect(gogOAuth.credential.accountHint, isNull);

      final jastLogin = StoreAccount.parse(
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
      expect(jastLogin.credential, isA<JastLoginCredential>());
      expect(jastLogin.credential.accountHint, 'player@example.com');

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
            return _FakeProcess(stdinBytes, exitCodeValue: 0);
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
      destinationKind: 'game',
      targetName: 'SteamGame',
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
          }) async => _FakeProcess(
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
    late _FakeProcess runningProc;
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
            runningProc = _FakeProcess(<int>[]);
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
            return _FakeProcess(<int>[], exitCodeValue: 0);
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
            return _FakeProcess(<int>[], exitCodeValue: 0);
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
    late _FakeProcess runawayProc;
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
            runawayProc = _FakeProcess(<int>[]);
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
              return _FakeProcess(<int>[], exitCodeValue: 0);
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
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      bool grandchildDead() {
        final state = procState(grandchildPid!);
        return state == null || state == 'Z' || state == 'X';
      }

      while (!grandchildDead() && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      grandchildConfirmedDead = grandchildDead();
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
        () => Extensions.checkedDownloadDigest(externalStore, bad),
        throwsStateError,
      );
    }
    expect(
      Extensions.checkedDownloadDigest(externalStore, {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': digest,
      }),
      digest,
    );
    // Bundled store without liveDownload marker (export path) still requires sha256.
    expect(
      () => Extensions.checkedDownloadDigest(bundledStore, {
        'id': '1',
        'type': 'https',
        'url': 'https://$host/a',
        'sha256': null,
      }),
      throwsStateError,
    );
    // Only server-tagged bundled liveDownload may pass null sha256.
    expect(
      Extensions.checkedDownloadDigest(bundledStore, {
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
    for (final (store, product, okUrl) in [
      ('store-gog', '123', 'https://www.gog.com/downloads/game/en1installer0'),
    ]) {
      expect(
        () => Extensions.validateResolveUri(
          store,
          product,
          okUrl,
          Uri.parse(okUrl),
        ),
        returnsNormally,
        reason: '$store $okUrl',
      );
    }

    for (final (store, product, badUrl) in [
      ('store-gog', '123', 'https://www.gog.com/downloads/'),
      ('store-gog', '123', 'https://www.gog.com/downloads/../account/logout'),
      ('store-gog', '123', 'https://www.gog.com/downloads/%2e%2e/secret'),
      ('store-gog', '123', 'https://www.gog.com/downloads/%2fsecret'),
      ('store-gog', '123', 'https://www.gog.com/downloads/a//b'),
      ('store-gog', '123', 'https://www.gog.com/downloads/game?extra=1'),
      ('store-gog', '123', 'https://www.gog.com/downloads/game%0d%0a'),
      ('store-gog', '123', 'https://www.gog.com/account/settings'),
      (
        'store-dlsite',
        'RJ123456',
        'https://www.dlsite.com/home/download/=/product_id/RJ123456.html',
      ),
      (
        'store-denpasoft',
        'pkg_1',
        'https://denpasoft.com/my-account/downloads/?download_file=pkg_1&order=wc_1',
      ),
      ('store-mangagamer', '12', 'https://www.mangagamer.com/user/download/12'),
      ('store-unknown', '12', 'https://example.com/downloads/12'),
    ]) {
      expect(
        () => Extensions.validateResolveUri(
          store,
          product,
          badUrl,
          Uri.parse(badUrl),
        ),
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
          expect(uri.path, '/api/v2/grids/game/9');
          expect(uri.queryParameters['nsfw'], 'false');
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
              return _FakeProcess(<int>[], exitCodeValue: 0);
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
            approved('1', direct: true),
            approved('7', adult: true),
            approved('9'),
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
            'purchases': [approved('2')],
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
          'purchases': [approved('2', adult: false)],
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
          final export = jsonEncode([approved('123')]);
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
        await fakePackage(
          script: "(api,op,input)=>({available:api.secrets(),text:api.http(input.url)})",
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
              return _FakeProcess(<int>[], exitCodeValue: 0);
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
      final extRoot = await Directory(p.join(temp.path, 'ext-meta-acct'))
          .create();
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

  group('Non-cookie store auth, .session separation and DLsite worker', () {
    test('session file updates do not change revision and clear with credential', () async {
      final extRoot = await Directory.systemTemp.createTemp('vnv-sess-');
      addTearDown(() => extRoot.delete(recursive: true));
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
      expect(
        await secretStore.readSession(data),
        {'accessToken': 'at-1'},
      );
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
      final fixture = _Fixture();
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
      final extRoot = await Directory.systemTemp.createTemp('vnv-dlsite-');
      addTearDown(() => extRoot.delete(recursive: true));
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
        return _FakeDlsiteProcess((req) async {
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

      final worker = DlsiteWorker(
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
        dlsiteWorker: worker,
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
        worker.login(loginId: 'user@example.com', password: 'secret'),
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
      final fixture = _Fixture();
      final extRoot = await Directory.systemTemp.createTemp('vnv-refresh-');
      addTearDown(() => extRoot.delete(recursive: true));
      final auth = StoreAuthClient(transport: fixture);
      final manager = Extensions(
        root: extRoot,
        bundled: sources,
        worker: worker,
        secretKey: SecretKey(List.filled(32, 4)),
        allowedHosts: {host},
        transport: fixture,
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

class _FakeIOSink implements IOSink {
  _FakeIOSink(this._onClose);
  final Future<void> Function(String) _onClose;
  final _bytes = <int>[];
  final _done = Completer<void>();

  @override
  void add(List<int> data) => _bytes.addAll(data);

  @override
  Future<void> close() async {
    await _onClose(utf8.decode(_bytes));
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDlsiteProcess implements Process {
  _FakeDlsiteProcess(this._handler);
  final Future<(int, Json)> Function(Json) _handler;
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();
  late final IOSink _stdin = _FakeIOSink((raw) async {
    final (code, response) = await _handler(jsonDecode(raw) as Json);
    _stdout.add(utf8.encode(jsonEncode(response)));
    await _stdout.close();
    await _stderr.close();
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
  int get pid => 12345;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(-9);
    return true;
  }
}
