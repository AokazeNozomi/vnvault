// Invoked by check_deployment.dart inside a disposable, isolated network.
// Use the temporary Caddy CA and reject any other endpoint or redirect.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

typedef Json = Map<String, dynamic>;
typedef Action = Future<Json> Function(String action, Json data);

void check(bool success, String message) {
  if (!success) throw StateError(message);
}

/// The bundled worker sees an approved synthetic catalog. No download or
/// external account is used. Verify the sealed catalog again after restore.
Future<void> store(
  Action rpc,
  Action admin,
  String site, {
  required bool install,
  required Future<void> Function(String, Json) rejectReview,
}) async {
  const id = 'store-itch';
  List<Json> rows(Json data) =>
      (data['extensions'] as List<dynamic>).cast<Json>();
  Future<Json> current() async =>
      rows(await rpc('extension/catalog', {}))
          .singleWhere((item) => item['id'] == id);
  Future<void> update(String action, Json data) async {
    final item = await current();
    await admin(action, {
      'id': id,
      'expectedApproval': item['approval'],
      'expectedRevision': item['revision'],
      ...data,
    });
  }

  if (install) {
    final entries = rows(await rpc('extension/repository', {'url': 'bundled'}));
    check(
      entries.any((e) => e['id'] == 'metadata-erogamescape') ==
          (site == 'private'),
      'Incorrect repository policy',
    );
    final package = entries.singleWhere((e) => e['id'] == id);
    await admin('installApproved', {
      'url': 'bundled',
      'id': id,
      'expectedDigest': package['sha256'],
      'expectedApproval': package['approval'],
      'expectedRevision': null,
    });
    await update('configureApproved', {'action': 'disable'});
    check((await current())['enabled'] == false, 'Store remained enabled');
    await update('configureApproved', {'action': 'enable'});
    final reviewed = await current();
    await update('credentialApproved', {
      'credential': jsonEncode([
        for (final number in [1, 2])
          {
            'id': '$number',
            'title': '$site-fixture-$number',
            'isAdult': number == 2,
            'url': 'https://downloads.example.org/$number.zip',
            'sha256': '0' * 64,
          },
      ]),
    });
    await rejectReview('configureApproved', {
      'id': id,
      'action': 'remove',
      'expectedApproval': reviewed['approval'],
      'expectedRevision': reviewed['revision'],
    });
    final configured = await current();
    for (final operation in ['configureApproved', 'credentialApproved']) {
      final review = {
        'id': id,
        'expectedApproval': configured['approval'],
        if (operation == 'configureApproved')
          'action': 'remove'
        else
          'credential': '',
      };
      await rejectReview(operation, review);
      for (final malformed in [null, 7, '']) {
        await rejectReview(operation, {
          ...review,
          'expectedRevision': malformed,
        });
      }
    }
    check(
      (await current())['revision'] == configured['revision'],
      'Rejected operation changed the reviewed installation',
    );
  }
  final item = await current();
  check(
    item['configured'] == true &&
        item['enabled'] == true &&
        item['canMirror'] == true,
    'Missing store configuration',
  );
  final result = await rpc('extension/invoke', {
    'id': id,
    'operation': install ? 'refresh' : 'cached',
    'input': '{}',
  });
  final products = (result['items'] as List<dynamic>).cast<Json>();
  check(
    products.length == (site == 'private' ? 2 : 1) &&
        products.every((row) => row['title'] == '$site-fixture-${row['id']}') &&
        products.any((row) => row['id'] == '1') &&
        !jsonEncode(result).contains('downloads.example.org'),
    'Unexpected store catalog',
  );
  final snapshot = File('/tmp/snapshot');
  if (install) {
    await snapshot.writeAsString(result['snapshot'] as String);
  } else {
    check(
      await snapshot.readAsString() == result['snapshot'],
      'Catalog changed',
    );
  }
}

Future<void> main(List<String> args) async {
  final site = Platform.environment['TEST_SITE'];
  if (site != 'standard.test' && site != 'private.test') {
    throw StateError('Run via tool/check_deployment.dart');
  }
  final title = site!.split('.').first;
  final origin = 'https://$site';
  final client =
      HttpClient(
          context: SecurityContext()..setTrustedCertificates('/tmp/root.crt'),
        )
        ..connectionTimeout = const Duration(seconds: 10)
        ..findProxy = (_) => 'DIRECT';
  var cookie = '';
  final credentials = File('/tmp/credentials');

  Future<String> call(
    String path, {
    Json? data,
    String? key,
    String? browser,
    int expected = 200,
    bool checkingReady = false,
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(
      data == null ? 'GET' : 'POST',
      Uri.parse('$origin$path'),
    );
    request.followRedirects = false;
    if (key != null) {
      request.headers.set('Authorization', 'Bearer $key');
    } else {
      if (cookie.isNotEmpty) request.headers.set('Cookie', cookie);
      if (data != null) request.headers.set('Origin', browser ?? origin);
    }
    headers.forEach(request.headers.set);
    if (data != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(data)));
    }
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await utf8.decoder.bind(response).join();
    if (checkingReady && const {502, 503, 504}.contains(response.statusCode)) {
      throw const _Pending();
    }
    check(
      response.statusCode == expected,
      '$path expected $expected, got ${response.statusCode}',
    );
    for (final item in response.cookies) {
      if (item.name == '__Host-vnvault') {
        check(
          item.secure && item.httpOnly && item.path == '/',
          'Invalid session cookie',
        );
        cookie = '${item.name}=${item.value}';
      }
    }
    return text;
  }

  Future<Json> rpc(String path, Json data, {String? key}) async {
    final body = jsonDecode(await call('/api/rpc/$path', data: data, key: key));
    return (body is String ? jsonDecode(body) : body) as Json;
  }

  Future<Json> admin(String action, [Json data = const {}]) =>
      rpc('admin/execute', {'action': action, 'payload': jsonEncode(data)});
  Future<Json> save(String key, Json data) =>
      rpc('save/sync', {'id': 1, 'request': jsonEncode(data)}, key: key);
  const list = '/api/rpc/library/list';
  const offset = {'offset': 0};
  try {
    final phase = args.single;
    check(await call('/healthz') == 'ok', 'Health check failed');
    check(
      (await call('/')).contains('flutter_bootstrap.js'),
      'Missing admin UI',
    );
    // The web and RPC listeners are separate. A newly recreated web server
    // can pass /healthz before Caddy has a working upstream for RPC. Only
    // retry the anonymous read here, never a mutation or a failed assertion.
    for (var attempt = 0; ; attempt++) {
      try {
        await call(list, data: offset, expected: 401, checkingReady: true);
        break;
      } on _Pending {
        if (attempt >= 20) throw StateError('RPC did not become ready');
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    if (phase == 'isolation') {
      final foreign =
          jsonDecode(await File('/tmp/foreign').readAsString()) as Json;
      final own = jsonDecode(await credentials.readAsString()) as Json;
      // The manifest index is intentionally in memory. A restart clears it.
      // Verify the bytes still compose to the original digest before testing
      // whether an unaffiliated client can read that exact live manifest.
      cookie = own['cookie'] as String;
      final build = await admin('compose', {'id': 1, 'patch': ''});
      check(build['build'] == own['build'], 'Build changed across restart');
      cookie = '';
      final file = '/api/v1/files/${own['build']}/0';
      const history = {'id': 1, 'request': '{"op":"history"}'};
      const hosts = '/api/rpc/play/hosts';
      final valid = own['key'] as String;
      await call(file, key: valid);
      await call('/api/rpc/save/sync', data: history, key: valid);
      await call(hosts, data: {}, key: valid);
      for (final key in [foreign['key'] as String, null]) {
        cookie = key == null ? foreign['cookie'] as String : '';
        await call(list, data: offset, key: key, expected: 401);
        await call(file, key: key, expected: 401);
        await call(
          '/api/rpc/save/sync',
          data: history,
          key: key,
          expected: 401,
        );
        await call(hosts, data: {}, key: key, expected: 401);
      }
      stdout.writeln('PASS');
      return;
    }
    final String key;
    final String id;
    final String? oldBuild;
    final String? oldSave;
    if (phase == 'setup') {
      final random = Random.secure();
      final login = {
        'username': 'site-admin',
        'password': base64UrlEncode(
          List.generate(32, (_) => random.nextInt(256)),
        ),
      };
      await call(
        '/auth/setup',
        data: login,
        browser: 'https://other.test',
        expected: 403,
      );
      await call('/auth/setup', data: login);
      check(cookie.isNotEmpty, 'Missing setup session');
      await File('/tmp/login.json').writeAsString(jsonEncode(login));
      final issued = jsonDecode(
        await call(
          '/auth/api-keys',
          data: {
            'name': 'player',
            'scopes': [
              'library.read',
              'library.download',
              'saves.write',
              'sessions.control',
            ],
          },
        ),
      ) as Json;
      key = issued['token'] as String;
      id = issued['id'] as String;
      oldBuild = oldSave = null;
      await admin('override', {'id': 1, 'title': 'edited-$title'});
      await admin('import', {
        'matches': [
          {'folder': title, 'vndbId': 'v17'},
        ],
      });
    } else {
      final saved = jsonDecode(await credentials.readAsString()) as Json;
      key = saved['key'] as String;
      id = saved['id'] as String;
      cookie = saved['cookie'] as String;
      oldBuild = saved['build'] as String;
      oldSave = saved['revision'] as String;
    }
    if (phase == 'install' || phase == 'catalog') {
      for (final (action, payload) in [
        ('jobs', '{}'),
        ('overview', '{"credential":"private-marker"'),
        ('rescan', '[]'),
        ('compose', '{"id":1,"patch":7}'),
      ]) {
        final rejection = await call(
          '/api/rpc/admin/execute',
          data: {'action': action, 'payload': payload},
          expected: 400,
        );
        check(rejection == 'Invalid admin operation', 'Unexpected admin error');
      }
      const profile = '/api/rpc/library/profile';
      final browser = jsonDecode(await call(profile, data: {}));
      final client = jsonDecode(await call(profile, data: {}, key: key));
      check(
        browser is String &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(browser) &&
            browser == client,
        'Unexpected profile identity',
      );
      await store(
        rpc,
        admin,
        title,
        install: phase == 'install',
        rejectReview: (operation, review) async {
          final body = await call(
            '/api/rpc/admin/execute',
            data: {'action': operation, 'payload': jsonEncode(review)},
            expected: 400,
          );
          check(
            body == 'stale_extension_review',
            'Unexpected review rejection',
          );
        },
      );
      stdout.writeln('PASS');
      return;
    }
    if (phase == 'revoke') {
      await call(list, data: offset, key: key);
      await call(list, data: offset);
      await call('/auth/api-keys/revoke', data: {'id': id});
      await call(list, data: offset, key: key, expected: 401);
      final oldCookie = cookie;
      await call('/auth/logout', data: {});
      cookie = oldCookie;
      await call(list, data: offset, expected: 401);
      cookie = '';
      final login =
          jsonDecode(await File('/tmp/login.json').readAsString()) as Json;
      await call('/auth/login', data: login);
      check(
        cookie.isNotEmpty && cookie != oldCookie,
        'Fresh login failed after restore',
      );
      await call(list, data: offset);
      await call('/auth/logout', data: {});
      stdout.writeln('PASS');
      return;
    }
    await call('/auth/api-keys', key: key, expected: 403);
    final summary = await admin('overview');
    check(summary['storage'] != null, 'Missing storage status');
    final imports = phase == 'restored'
        ? (jsonDecode(
            await File('/tmp/matches.json').readAsString(),
          ) as List<dynamic>).cast<Json>()
        : const <Json>[];
    final count = imports.length + 1;
    check((await admin('rescan'))['count'] == count, 'Rescan count mismatch');
    if (imports.isNotEmpty) {
      final payload = {'matches': imports};
      check(
        (await admin('import', payload))['count'] == imports.length,
        'Missing import',
      );
      check(
        (await admin('import', payload))['count'] == 0,
        'Repeat import modified matches',
      );
      check(
        (await admin('import', {
              'matches': [
                {'folder': title, 'vndbId': 'v42'},
              ],
            }))['count'] ==
            0,
        'Manual match replaced',
      );
      check((await admin('rescan'))['count'] == count, 'Changed library count');
    }
    final rows = <Json>[];
    while (rows.length < count) {
      final page = (jsonDecode(
        await call(list, data: {'offset': rows.length}, key: key),
      ) as List<dynamic>).cast<Json>();
      check(page.isNotEmpty && page.length <= 100, 'Missing library page');
      rows.addAll(page);
    }
    final byFolder = {for (final item in rows) item['folder']: item};
    check(
      rows.length == count && byFolder.length == count,
      'Duplicate or unexpected entries',
    );
    for (final item in imports) {
      check(
        byFolder[item['folder']]?['vndbId'] == item['vndbId'],
        'Wrong match after rescan',
      );
    }
    final row = byFolder[title]!;
    check(
      row['folder'] == title &&
          row['title'] == 'edited-$title' &&
          row['vndbId'] == 'v17',
      'Library identity, metadata or manual override changed',
    );
    final build =
        (await admin('compose', {'id': 1, 'patch': ''}))['build'] as String;
    if (oldBuild != null) {
      check(build == oldBuild, 'Manifest changed after restore');
    }
    final file = '/api/v1/files/$build/0';
    check(
      await call(
            file,
            key: key,
            headers: {'Range': 'bytes=0-3'},
            expected: 206,
          ) ==
          'game',
      'Incorrect byte range',
    );
    await call('/api/v1/files/$build/99', key: key, expected: 403);
    // A single block of three bytes ("abc") exercises durable save history.
    final String revision;
    if (oldSave == null) {
      final start = await save(key, {
        'op': 'begin',
        'bytes': 3,
        'files': 1,
        'digest':
            'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      });
      revision = start['id'] as String;
      await save(key, {
        'op': 'write',
        'id': revision,
        'part': 0,
        'payload': 'YWJj',
      });
      check(
        (await save(key, {'op': 'commit', 'id': revision}))['current'] == true,
        'Save commit failed',
      );
      await credentials.writeAsString(
        jsonEncode({
          'key': key,
          'id': id,
          'cookie': cookie,
          'build': build,
          'revision': revision,
        }),
      );
    } else {
      revision = oldSave;
    }
    final block = await save(key, {'op': 'read', 'id': revision, 'part': 0});
    check(block['payload'] == 'YWJj', 'Save mismatch');
    stdout.writeln('PASS');
  } finally {
    client.close(force: true);
  }
}

class _Pending implements Exception {
  const _Pending();
}
