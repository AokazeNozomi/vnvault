@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_server/src/play/broker.dart';

import '../../vnvault_host/test/support/managed_child.dart';
import '../../vnvault_host/test/support/save_ledger.dart';

/// Exercise the real agent, broker, save client and process supervisor.
/// Only the Selkies control plane, RPC routing and durable ledger are fixtures.
final class _Fixture {
  final secret = 'x' * 32;
  final ledger = SaveLedger();
  var firstPoll = Completer<void>();
  final revoked = Completer<void>();
  Completer<void>? holdCleanup;
  int displayCalls = 0;
  bool waitForRevoke = false;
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
    if (!rpc) displayCalls++;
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
          if (token == null && waitForRevoke && !revoked.isCompleted) {
            revoked.complete();
            await holdCleanup?.future;
          }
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

  Future<Process> launch(
    Directory root,
    int port, {
    Object expected = 0,
  }) async {
    firstPoll = Completer<void>();
    final agent = await Process.start(
      Platform.resolvedExecutable,
      ['../vnvault_host/bin/agent.dart'],
      includeParentEnvironment: false,
      environment: {
        'PATH': '/usr/bin:/bin',
        'HOME': root.path,
        'RPC_BASE': 'http://127.0.0.1:$port/',
        'HOST_AGENT_KEY': 'agent-fixture',
        'HOST_ID': 'desk',
        'HOST_SECRET': secret,
        'HOST_TITLES': '${root.path}/titles.json',
        'HOST_SAVE_PATHS': jsonEncode({'1': root.path}),
        'SELKIES_PORT': '$port',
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
      expect(code, expected);
    });
    // Cold JIT startup is separate from the bounded lease transitions.
    final registered = await Future.any([
      firstPoll.future.then((_) => true),
      agent.exitCode.then((_) => false),
    ]);
    expect(registered, isTrue);
    expect(host['status'], 'idle');
    return agent;
  }
}

void main() {
  test('unconfigured games never touch the display on boot or exit', () async {
    final fixture = _Fixture();
    final root = await Directory.systemTemp.createTemp('host-unconfigured-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(fixture.handle);
    await File('${root.path}/titles.json').writeAsString('{}');
    final agent = await fixture.launch(root, server.port);
    await expectLater(fixture.control('start'), throwsStateError);
    agent.kill();
    expect(await agent.exitCode, 0);
    expect(fixture.displayCalls, 0);
  });

  for (final child in ['agent_watchdog', 'game_supervisor']) {
    test('failed $child cannot turn close into a false success', () async {
      final fixture = _Fixture();
      final root = await Directory.systemTemp.createTemp('host-failure-');
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen(fixture.handle);
      final save = await File('${root.path}/Saves/slot')
          .create(recursive: true);
      await save.writeAsString('durable');
      // The test game exits on its own if its worker disappears. Never
      // leave an orphaned game outside the supervisor being tested.
      await File('${root.path}/titles.json').writeAsString(
        jsonEncode({
          '1': [
            '/bin/sh',
            '-c',
            r'parent=$PPID; while test -d "/proc/$parent"; do sleep 0.1; done',
          ],
        }),
      );
      final failedWorker = child == 'game_supervisor';
      final agent = await fixture.launch(
        root,
        server.port,
        expected: failedWorker ? -ProcessSignal.sigkill.signalNumber : isNot(0),
      );
      await fixture.attach('start');
      final initial = fixture.ledger.records.single['id'];
      final transfers = fixture.transfers;
      await save.writeAsString('local progress', flush: true);
      signalManagedChild(
        agent,
        child,
        failedWorker ? ProcessSignal.sigkill : ProcessSignal.sigstop,
      );
      final code = await agent.exitCode.timeout(const Duration(seconds: 11));
      expect(fixture.token == null, isTrue);
      expect(fixture.connected, isFalse);
      expect(await save.readAsString(), 'local progress');
      if (failedWorker) {
        // The failed stop and the subsequent close must both leave the
        // watchdog armed. It kills the agent on EOF instead of clearing.
        expect(code, -ProcessSignal.sigkill.signalNumber);
        expect(fixture.transfers, transfers);
        expect(fixture.ledger.records.single['id'], initial);
        expect(fixture.host['state'], isNot('idle'));
      } else {
        // Release failed after a clean game stop. Publish the confirmed
        // exit save, then surface the unresponsive watchdog.
        expect(code, isNot(0));
        expect(fixture.ledger.records, hasLength(2));
        expect(fixture.ledger.records.last['parent'], initial);
        expect(fixture.ledger.records.last['current'], isTrue);
      }
    });
  }

  for (final failure in [
    'broker restart',
    'lease expiry',
    'SIGSTOP',
    'SIGKILL',
  ]) {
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
      final lostAgent = failure.startsWith('SIG');
      final agent = await fixture.launch(
        root,
        server.port,
        expected: lostAgent ? -ProcessSignal.sigkill.signalNumber : 0,
      );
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
      if (lostAgent) {
        fixture.waitForRevoke = true;
        final drain = fixture.holdCleanup = Completer<void>();
        try {
          expect(
            agent.kill(
              failure == 'SIGSTOP'
                  ? ProcessSignal.sigstop
                  : ProcessSignal.sigkill,
            ),
            isTrue,
          );
          await fixture.revoked.future.timeout(const Duration(seconds: 11));
          expect(fixture.connected, isFalse);
          expect(fixture.token == null, isTrue);
          expect(await agent.exitCode, -ProcessSignal.sigkill.signalNumber);
          // A new owner must not overlap the old watchdog's in-flight
          // revocation, even though the parent PID has already exited.
          await expectLater(
            ServerSocket.bind(
              InternetAddress(
                '@vnvault-selkies-${server.port}-watchdog',
                type: InternetAddressType.unix,
              ),
              0,
            ),
            throwsA(isA<SocketException>()),
          );
        } finally {
          drain.complete();
        }
        for (var i = 0; i < 100 && statuses.any((s) => s.existsSync()); ++i) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(statuses.any((s) => s.existsSync()), isFalse);
        expect(fixture.transfers, transfers);
        expect(fixture.ledger.records.single['id'], durable);
        fixture.broker = fixture.newBroker();
        final replacement = await fixture.launch(root, server.port);
        await fixture.attach('start');
        expect(fixture.token != null, isTrue);
        replacement.kill();
        expect(await replacement.exitCode, 0);
        expect(fixture.token == null, isTrue);
        expect(fixture.connected, isFalse);
        return;
      }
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
