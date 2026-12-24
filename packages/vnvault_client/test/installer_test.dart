import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vnvault_client/installer.dart';

String manifest(Map<String, String> contents) {
  final message = <String, Object>{
    'version': 1,
    'id': 5,
    'patch': '',
    'executable': 'game.exe',
    'files': [
      for (final e in contents.entries)
        {
          'path': e.key,
          'size': utf8.encode(e.value).length,
          'sha256': sha256.convert(utf8.encode(e.value)).toString(),
        },
    ],
  };
  message['build'] = sha256
      .convert(utf8.encode(jsonEncode(message)))
      .toString();
  return jsonEncode(message);
}

void main() {
  late Directory root;
  late GameInstaller installer;
  late HttpServer server;
  late List<String> files;
  late List<String> hits;
  late bool redirect;
  late int throttles;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('installer-');
    files = ['abcdef', 'text'];
    hits = [];
    redirect = false;
    throttles = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      final headers = request.headers;
      expect(
        headers.value(HttpHeaders.authorizationHeader),
        'Bearer credential',
      );
      final index = request.uri.pathSegments.last;
      final range = headers.value(HttpHeaders.rangeHeader);
      hits.add('$index/${range ?? ""}');
      if (throttles > 0) {
        throttles--;
        response.statusCode = 429;
        response.headers.set(HttpHeaders.retryAfterHeader, '0');
        return response.close();
      }
      if (redirect) {
        response.statusCode = 302;
        response.headers.set(HttpHeaders.locationHeader, '/redirected');
        return response.close();
      }
      final body = files[int.parse(index)];
      final offset = range == null
          ? 0
          : int.parse(range.substring(6, range.length - 1));
      if (offset > 0) {
        response.statusCode = 206;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $offset-${body.length - 1}/${body.length}',
        );
      }
      expect(
        headers.value(HttpHeaders.ifMatchHeader),
        matches(RegExp(r'^"[a-f0-9]{64}"$')),
      );
      response.write(body.substring(offset));
      await response.close();
    });
    installer = GameInstaller(
      root: root,
      webBase: Uri.parse('http://127.0.0.1:${server.port}'),
      authorization: () async => 'Bearer credential',
    );
  });
  tearDown(() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  test('retries throttled downloads with a bounded budget', () async {
    throttles = 1;
    final first = await installer.install(manifest({'game.exe': 'abcdef'}));
    expect(hits, ['0/', '0/']);
    throttles = 10;
    await expectLater(
      installer.install(manifest({'game.exe': 'changed'})),
      throwsA(isA<HttpException>()),
    );
    expect(hits.length, 5);
    expect((await installer.executable(5))?.path, first.path);
  });

  test(
    'repair preserves the previous version and rollback checks it offline',
    () async {
      final before = await installer.install(manifest({'game.exe': 'abcdef'}));
      files[0] = 'new';
      final next = manifest({'game.exe': 'new'});
      final after = await installer.install(next);
      expect((await installer.install(next)).path, after.path);
      expect(hits.length, 2);
      await after.writeAsString('bad');
      final repaired = await installer.install(next);
      expect(await repaired.readAsString(), 'new');
      expect(hits.length, 3);
      await before.writeAsString('broken');
      await expectLater(installer.rollback(5), throwsFormatException);
      expect((await installer.executable(5))?.path, repaired.path);
      await before.writeAsString('abcdef');
      expect((await installer.rollback(5)).path, before.path);
      expect(hits.length, 3);
    },
  );

  test('resumes by byte offset, updates changed files only, carries saves and rolls back offline', () async {
    final base = manifest({
      'game.exe': 'abcdef',
      'Data/script': 'text',
      'empty': '',
    });
    final id = GameInstaller.buildId(base);
    final partial = File('${root.path}/5/pending-$id/0');
    await partial.parent.create(recursive: true);
    await partial.writeAsString('ab');
    expect(await installer.currentBuild(5), isNull);
    final original = await installer.install(base);
    expect(await original.readAsString(), 'abcdef');
    expect(await installer.currentBuild(5), id);
    expect(hits, ['0/bytes=2-', '1/']);
    final saves = File('${original.parent.path}/Saves/slot1');
    await saves.parent.create();
    await saves.writeAsString('before');
    files[1] = 'updated';
    final patch = manifest({'game.exe': 'abcdef', 'Data/script': 'updated'});
    final next = await installer.install(patch);
    expect(hits, ['0/bytes=2-', '1/', '1/']);
    final migrated = File('${next.parent.path}/Saves/slot1');
    expect(await migrated.readAsString(), 'before');
    await migrated.writeAsString('after');
    final offline = GameInstaller(
      root: root,
      webBase: installer.webBase,
      authorization: () async => throw StateError('offline'),
    );
    expect((await offline.executable(5))?.path, next.path);
    expect((await offline.rollback(5)).path, original.path);
    expect(await saves.readAsString(), 'after');
    expect(await offline.currentBuild(5), id);
  });

  test('corrupt partial data retries once without Range', () async {
    final base = manifest({'game.exe': 'abcdef'});
    final partial = File(
      '${root.path}/5/pending-${GameInstaller.buildId(base)}/0',
    );
    await partial.parent.create(recursive: true);
    await partial.writeAsString('xx');
    expect(await (await installer.install(base)).readAsString(), 'abcdef');
    expect(hits, ['0/bytes=2-', '0/']);
  });

  test('failed verification, redirects and cancellation preserve the active install', () async {
    final first = await installer.install(manifest({'game.exe': 'abcdef'}));
    final other = manifest({'game.exe': 'broken'});
    await expectLater(installer.install(other), throwsFormatException);
    await expectLater(
      installer.install(other, cancelled: () => true),
      throwsA(isA<InstallCancelled>()),
    );
    redirect = true;
    await expectLater(installer.install(other), throwsA(isA<HttpException>()));
    expect(hits, ['0/', '0/', '0/']);
    expect((await installer.executable(5))?.path, first.path);
    expect(await first.readAsString(), 'abcdef');
  });

  test('rejects unsafe or ambiguous paths and modified manifest data before transfer', () async {
    for (final name in [
      '../outside',
      '..\\outside',
      '.hidden',
      '/root',
      'foo:ads',
      'C:/foo',
      'COM1.txt',
      'dir//file',
      'Saves/slot',
      'GAME.EXE',
      'game.exe/child',
    ]) {
      final raw = manifest({'game.exe': 'abcdef', name: 'text'});
      await expectLater(
        installer.install(raw),
        throwsFormatException,
        reason: name,
      );
    }
    final raw = manifest({'game.exe': 'abcdef'});
    await expectLater(
      installer.install(raw.replaceFirst('"id":5', '"id":6')),
      throwsFormatException,
    );
    expect(hits, isEmpty);
  });
}
