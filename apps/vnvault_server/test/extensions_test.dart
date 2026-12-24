import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runner.dart';
import 'package:vnvault_server/src/extensions/transport.dart';

class _Fixture extends ProviderTransport {
  String? auth;
  Uri? requested;
  Future<String> Function(Uri, String?)? route;

  @override
  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    int limit = 3 << 20,
  }) async {
    auth = authorization;
    requested = uri;
    return await route?.call(uri, body) ?? 'hello';
  }

  @override
  Future<File> download(
    Uri uri,
    String hash,
    Directory stage, {
    String? authorization,
  }) async {
    auth = authorization;
    requested = uri;
    return File(p.join(stage.path, hash));
  }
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
    },
  );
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
    final rows =
        (await manager.repository('bundled'))['extensions'] as List<Json>;
    final ids = rows.map((e) => e['id']).toSet();
    expect(
      ids,
      containsAll([
        'metadata-vndb',
        'store-steam',
        'store-itch',
        'store-dlsite',
      ]),
    );
    for (final row in rows) {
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

  group('native QuickJS', () {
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
                'titles': <String>[],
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
              {'id': 'r1', 'has_ero': false, 'minage': 12},
              {'id': 'r2', 'has_ero': true, 'minage': 18},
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
  }, skip: !linux);
}
