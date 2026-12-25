@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_server/src/play/broker.dart';

import '../../vnvault_host/test/support/save_ledger.dart';

/// Exercise the real agent, broker, save client and process supervisor.
/// Only the Selkies control plane, RPC routing and durable ledger are fixtures.
final class _Fixture {
  final secret = 'x' * 32;
  final ledger = SaveLedger();
  final firstPoll = Completer<void>();
  int elapsed = 0;
  bool orphaned = false;
  int transfers = 0;
  bool connected = false;
  String? token;
  late HostBroker broker = newBroker();
  Map<String, Object?> get host => broker.overview().single;
  String get generation => host['generation'] as String;

  HostBroker newBroker() => HostBroker(
    jsonEncode([
      {
        'id': 'desk',
        'name': 'Desk',
        'owner': 'player',
        'endpoint': 'wss://display.invalid/',
        'secret': secret,
      },
    ]),
    milliseconds: () => elapsed,
  );

  Future<void> handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final args = body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final response = request.response;
    response.headers.contentType = ContentType.json;
    final rpc = request.uri.path.startsWith('/hostAgent/');
    final key = rpc ? 'agent-fixture' : 'display-fixture';
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Bearer $key') {
      response.statusCode = 401;
    } else {
      switch (request.uri.path) {
        case '/hostAgent/poll':
          final reply = broker.poll(
            args['host'] as String,
            args['report'] as String,
          );
          if ((jsonDecode(reply) as Map<String, dynamic>)['command'] ==
              'orphan') {
            orphaned = true;
          }
          if (!firstPoll.isCompleted) firstPoll.complete();
          response.write(jsonEncode(reply));
        case '/hostAgent/sync':
          transfers++;
          final entry = args['id'] as int;
          final owner = broker.saveOwner(
            args['host'] as String,
            args['secret'] as String,
            entry,
          );
          expect(owner, 'player');
          response.write(
            jsonEncode(await ledger.send(entry, args['request'] as String)),
          );
        case '/api/tokens':
          connected = false;
          token = args.keys.firstOrNull;
          response.write('{}');
        case '/api/sessions':
          response.write(
            jsonEncode({
              'sessions': [
                if (connected && token != null)
                  {'id': 'viewer', 'role': 'controller'},
              ],
            }),
          );
        case '/api/status':
          response.write('{"current_mode":"websockets"}');
        default:
          response.statusCode = 404;
      }
    }
    await response.close();
  }

  Future<String> control(String action) =>
      broker.control('player', 'desk', 1, action);

  Future<void> attach(String action) async {
    final response = jsonDecode(await control(action)) as Map<String, dynamic>;
    expect(token != null && token == response['token'], isTrue);
    expect(host['status'], 'waiting');
    connected = true;
    await waitFor('running');
  }

  Future<void> waitFor(String status) async {
    for (var i = 0; i < 200; i++) {
      if (host['status'] == status) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('Expected $status, got ${host['status']}');
  }
}

void main() {
  for (final failure in ['broker restart', 'lease expiry']) {
    test('viewer loss and $failure preserve hosted progress', () async {
      final fixture = _Fixture();
      final root = await Directory.systemTemp.createTemp('host-lifecycle-');
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen(fixture.handle);
      final titles = File('${root.path}/titles.json');
      final save = await File('${root.path}/Saves/slot')
          .create(recursive: true);
      await save.writeAsString('durable');
      await titles.writeAsString(
        jsonEncode({
          '1': [
            '/bin/sh',
            '-c',
            r'''
echo $$ > "$1/leader"
/usr/bin/setsid /bin/sh -c 'echo $$ > "$1/child"; exec sleep 120' worker "$1" &
wait
''',
            'fixture',
            root.path,
          ],
        }),
      );
      final agent = await Process.start(
        Platform.resolvedExecutable,
        ['../vnvault_host/bin/agent.dart'],
        includeParentEnvironment: false,
        environment: {
          'PATH': '/usr/bin:/bin',
          'HOME': root.path,
          'RPC_BASE': 'http://127.0.0.1:${server.port}/',
          'HOST_AGENT_KEY': 'agent-fixture',
          'HOST_ID': 'desk',
          'HOST_SECRET': fixture.secret,
          'HOST_TITLES': titles.path,
          'HOST_SAVE_PATHS': jsonEncode({'1': root.path}),
          'SELKIES_PORT': '${server.port}',
          'SELKIES_MASTER_TOKEN': 'display-fixture',
        },
      );
      unawaited(agent.stdout.drain<void>());
      unawaited(agent.stderr.drain<void>());
      addTearDown(() async {
        agent.kill();
        final code = await agent.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () async {
            agent.kill(ProcessSignal.sigkill);
            return agent.exitCode;
          },
        );
        expect(code, 0);
      });

      // Compiling the CLI on a cold checkout is separate from the bounded
      // transitions of an already registered agent.
      final registered = await Future.any([
        fixture.firstPoll.future.then((_) => true),
        agent.exitCode.then((_) => false),
      ]);
      expect(registered, isTrue);
      expect(fixture.host['status'], 'idle');
      await fixture.attach('start');
      final durable = fixture.ledger.records.single['id'];
      final first = fixture.token;
      final before = fixture.generation;
      // Running is reported as soon as the launcher is resumed. Wait for
      // the game to finish spawning its detached helper before disconnecting.
      Future<File> statusOf(String name) async {
        final marker = File('${root.path}/$name');
        for (var i = 0; i < 200; i++) {
          if (marker.existsSync()) {
            final value = int.tryParse(marker.readAsStringSync().trim());
            if (value != null) return File('/proc/$value/status');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        fail('Missing $name process marker');
      }

      final statuses = [
        for (final name in ['leader', 'child']) await statusOf(name),
      ];
      // Lose the viewer without sending any detach command.
      fixture.connected = false;
      await fixture.waitFor('suspended');
      bool paused(File status) =>
          status.readAsStringSync().contains('T (stopped)');
      expect(statuses.every(paused), isTrue);
      expect(fixture.token == null, isTrue);
      await expectLater(fixture.control('resume:$before'), throwsStateError);
      await fixture.attach('resume:${fixture.generation}');
      expect(fixture.token != first, isTrue);
      expect(statuses.any(paused), isFalse);
      final stale = fixture.generation;
      final transfers = fixture.transfers;
      final restart = failure == 'broker restart';
      if (restart) {
        await save.writeAsString('new progress', flush: true);
        fixture.broker = fixture.newBroker();
      } else {
        fixture.elapsed += 8000;
      }
      expect(fixture.host['status'], 'offline');
      await fixture.waitFor('idle');
      expect(fixture.orphaned, isTrue);
      expect(fixture.token == null, isTrue);
      expect(statuses.any((s) => s.existsSync()), isFalse);
      expect(fixture.transfers, transfers);
      expect(fixture.ledger.records.single['id'], durable);
      expect(fixture.ledger.records.single['current'], isTrue);
      expect(
        () => fixture.broker.saveOwner('desk', fixture.secret, 1),
        throwsStateError,
      );
      await expectLater(fixture.control('resume:$stale'), throwsStateError);

      // Reconcile newer local progress only on an authorized launch. In the
      // other scenario simulate losing the local copy after process loss.
      expect(save.readAsStringSync(), restart ? 'new progress' : 'durable');
      if (!restart) await save.delete();
      await fixture.control('start');
      expect(save.readAsStringSync(), restart ? 'new progress' : 'durable');
      expect(fixture.ledger.records, hasLength(restart ? 2 : 1));
      if (restart) expect(fixture.ledger.records.last['parent'], durable);
      expect(fixture.ledger.records.last['current'], isTrue);
      await fixture.control('stop:${fixture.generation}');
      expect(fixture.host['status'], 'idle');
      expect(fixture.token == null, isTrue);
    });
  }
}
