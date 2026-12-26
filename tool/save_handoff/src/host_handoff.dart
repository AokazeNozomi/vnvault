import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:serverpod_client/serverpod_client.dart'
    show ServerpodClientException;
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'display_handoff.dart';
import 'handoff_common.dart';

// Live mode uses the production agent, session, broker, process supervisor and
// save clients. Only the controller API of the display and game are fixtures.
Future<File> buildAgent(Directory root) async {
  final output = Directory(p.join(root.path, 'agent'));
  await runDocker([
    'build',
    '--file',
    'apps/vnvault_host/Dockerfile',
    '--output',
    'type=local,dest=${output.path}',
    '.',
  ]);
  final agent = File(
    p.join(output.path, 'usr', 'local', 'bin', 'vnvault-agent'),
  );
  check(await agent.exists(), 'Missing exported host agent');
  stdout.writeln(
    'Built host agent ${await sha256.bind(agent.openRead()).first}',
  );
  return agent;
}

Future<Map<String, dynamic>> _control(Client client, String operation) async =>
    jsonDecode(await client.play.control(handoffHost, 1, operation))
        as Map<String, dynamic>;

Future<String> _generation(Client client, String state) async {
  final timer = Stopwatch()..start();
  while (timer.elapsed < const Duration(seconds: 20)) {
    final host = (jsonDecode(await client.play.hosts()) as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .singleWhere((row) => row['id'] == handoffHost);
    if (host['online'] == true && host['state'] == state) {
      check(
        host['entryId'] == (state == 'idle' ? null : 1),
        'Wrong host assignment',
      );
      final generation = host['generation'];
      if (generation is! String || generation.isEmpty) {
        throw StateError('Live mode requires session generation support');
      }
      return generation;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  throw TimeoutException('Host never reached $state');
}

Future<void> _staleLease(Client client, Map<String, dynamic> grant) async {
  final result = await _control(client, 'detach:${grant['lease'] as String}');
  check(result['state'] == 'superseded', 'Stale lease was accepted');
}

// This runs on the Deck. Its display credential travels back on the SSH pipe
// solely for delivery to the loopback display. Its detach lease stays here.
Future<void> resumeOnDeck(Client client) async {
  final generation = await _generation(client, 'suspended');
  final grant = await _control(client, 'resume:$generation');
  check(grant['state'] == 'waiting', 'Deck grant not ready');
  stdout
    ..writeln('granted')
    ..writeln(grant['token'] as String);
  await stdout.flush();
  check(receiveLine() == 'replaced', 'Missing takeover');
  await _staleLease(client, grant);
  stdout.writeln('superseded');
  await stdout.flush();
}

Future<void> liveHandoff(
  Client client,
  HandoffPeer host,
  HandoffPeer deck,
  SaveSync local,
  SecureDisplay? display,
) async {
  Future<void> command(String action, [String? credential]) async {
    host.process.stdin.writeln(
      credential == null ? action : '$action $credential',
    );
    await host.expect(action);
  }

  Future<SaveSnapshot> current() async =>
      (await local.history()).singleWhere((s) => s.current);
  final before = await current();
  await host.expect('listening');
  await display?.prewarm();
  await _generation(client, 'idle');
  final first = await _control(client, 'start');
  await display?.attachWindows(first);
  await command('attach', display == null ? first['token'] as String : null);
  if (display != null) await command('pointer');
  final windows = await _generation(client, 'running');
  await _control(client, 'detach:${first['lease'] as String}');
  await display?.confirmWindowsClosed();
  await _generation(client, 'suspended');
  await command('paused');
  stdout.writeln('PASS Windows detached. The supervised timer is frozen.');

  deck.process.stdin.writeln('resume');
  await deck.expect('granted');
  check(
    await deck.output.moveNext().timeout(const Duration(seconds: 10)),
    'Missing Deck grant',
  );
  final token = deck.output.current;
  check(
    RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token),
    'Invalid Deck credential',
  );
  await display?.attachDeck(token);
  await command('attach', display == null ? token : null);
  if (display != null) await command('space');
  final resumed = await _generation(client, 'running');
  check(windows != resumed, 'Generation did not rotate');
  await _staleLease(client, first);
  try {
    await _control(client, 'stop:$windows');
    throw StateError('Stale Windows stop accepted');
  } on ServerpodClientException {
    check(
      await _generation(client, 'running') == resumed,
      'Stale stop changed the host',
    );
  }
  stdout.writeln(
    'PASS Deck resumed the same timer. Stale Windows actions were rejected.',
  );

  final takeover = await _control(client, 'takeover:$resumed');
  await command('paused');
  deck.process.stdin.writeln('replaced');
  await deck.expect('superseded');
  await display?.attachWindows(takeover);
  await command('attach', display == null ? takeover['token'] as String : null);
  final returned = await _generation(client, 'running');
  check(returned != resumed, 'Takeover kept an old generation');
  check((await current()).id == before.id, 'Host uploaded while still running');
  await _control(client, 'stop:$returned');
  await display?.confirmWindowsClosed();
  await _generation(client, 'idle');
  await command('stopped');
  check(
    (await current()).parent == before.id,
    'Final save did not advance the Deck revision',
  );
  stdout.writeln(
    'PASS Windows took over exclusively. Stop committed the timer’s final save.',
  );
}

// No emulator, third-party game or user files. The final save is written
// only when the production process supervisor sends SIGTERM on stop.
Future<void> runTimerGame(Directory game) async {
  check(
    Platform.resolvedExecutable == '/participant' &&
        p.dirname(game.path) == '/tmp' &&
        p.basename(game.path).startsWith('vnvault-save-'),
    'Expected a disposable game directory',
  );
  for (final key in ['HOST_SECRET', 'HOST_AGENT_KEY', 'SELKIES_MASTER_TOKEN']) {
    check(!Platform.environment.containsKey(key), 'Agent credential leaked');
  }
  await verifySave(game, 'deck');
  var stopped = false;
  final signal = ProcessSignal.sigterm.watch().listen((_) => stopped = true);
  final timer = await File(p.join(game.path, 'ticks'))
      .open(mode: FileMode.append);
  try {
    await File(p.join(game.path, 'pid')).writeAsString('$pid', flush: true);
    while (!stopped) {
      timer.writeByteSync(1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    await writeSave(game, 'linux');
  } finally {
    await timer.close();
    await signal.cancel();
  }
}

class _ControllerDisplay {
  final master = randomToken();
  final issued = <String>{};
  String? active;
  bool connected = false;

  Future<void> serve(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer $master') {
        response.statusCode = HttpStatus.forbidden;
      } else if (request.uri.path == '/api/tokens' &&
          request.method == 'POST') {
        final table = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        if (table.isEmpty) {
          active = null;
          connected = false;
        } else {
          final key = table.keys.single;
          final config = table[key] as Map<String, dynamic>;
          check(
            !connected &&
                active == null &&
                issued.add(key) &&
                config['role'] == 'controller' &&
                config['mk_control'] == true,
            'Controller grant was reused or not exclusive',
          );
          active = key;
        }
        response.write('{}');
      } else if (request.uri.path == '/api/status') {
        response.write('{"current_mode":"websockets"}');
      } else if (request.uri.path == '/api/sessions') {
        response.write(
          jsonEncode({
            'sessions': [
              if (connected) {'id': issued.length, 'role': 'controller'},
            ],
          }),
        );
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } on Object {
      response.statusCode = HttpStatus.badRequest;
    } finally {
      await response.close();
    }
  }
}

class _TimerWitness {
  _TimerWitness(this.game);
  final Directory game;
  late final ticks = File(p.join(game.path, 'ticks'));
  int? _pid;
  String? _started;
  int _last = 0;

  Future<void> verify({required bool paused}) async {
    final pidFile = File(p.join(game.path, 'pid'));
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 12)) {
      if (await pidFile.exists() && await pidFile.length() != 0) {
        final id = int.parse(await pidFile.readAsString());
        final stat = await File('/proc/$id/stat').readAsString();
        final fields = stat.substring(stat.lastIndexOf(') ') + 2).split(' ');
        _pid ??= id;
        _started ??= fields[19];
        check(_pid == id && _started == fields[19], 'Host restarted the timer');
        final count = await ticks.length();
        if (paused) {
          check(
            fields.first == 'T' && count >= _last,
            'Timer was not suspended',
          );
          await Future<void>.delayed(const Duration(milliseconds: 600));
          check(
            await ticks.length() == count,
            'Timer advanced while suspended',
          );
          _last = count;
          return;
        }
        if (fields.first != 'T' && count >= _last + 3) {
          _last = count;
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('The timer did not advance');
  }

  Future<void> stopped() async {
    check(
      _pid != null && !await Directory('/proc/$_pid').exists(),
      'Supervised timer survived stop',
    );
    await verifySave(game, 'linux');
  }

  Future<void> input(String action) async {
    final events = File(p.join(game.path, 'events'));
    final expected = [
      'pointer-press',
      'pointer-release',
      if (action == 'space') ...['space-press', 'space-release'],
    ].join('\n');
    for (var i = 0; i < 100; i++) {
      if (await events.exists() &&
          (await events.readAsLines()).join('\n') == expected) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('Marker received unexpected input');
  }
}

Future<void> runAgentFixture(Directory game, {List<String>? display}) async {
  final input = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<String> receive() async {
    if (!await input.moveNext()) throw StateError('Host control pipe closed');
    return input.current;
  }

  final key = await receive();
  final secret = await receive();
  final timer = _TimerWitness(game);
  final fake = display == null ? _ControllerDisplay() : null;
  final http = fake == null
      ? null
      : await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  if (fake != null) http!.listen(fake.serve);
  final titles = File(p.join(game.path, 'titles.json'));
  await titles.writeAsString(
    jsonEncode({
      '1': display == null
          ? ['/participant', '--timer', game.path]
          : [p.join(display[1], 'marker'), game.path],
    }),
  );
  final agent = await Process.start(
    display == null ? '/host-agent' : p.join(display[1], 'vnvault-agent'),
    const [],
    environment: {
      'RPC_BASE': 'http://127.0.0.1:${display?[2] ?? handoffPort}/',
      'HOST_ID': handoffHost,
      'HOST_AGENT_KEY': key,
      'HOST_SECRET': secret,
      'HOST_TITLES': titles.path,
      'HOST_SAVE_PATHS': jsonEncode({'1': game.path}),
      'SELKIES_MASTER_TOKEN':
          fake?.master ?? Platform.environment['SELKIES_MASTER_TOKEN']!,
      'SELKIES_PORT': display?[3] ?? '${http!.port}',
    },
  );
  unawaited(agent.stdout.drain<void>());
  unawaited(agent.stderr.drain<void>());
  try {
    stdout.writeln('listening');
    while (await input.moveNext()) {
      final message = input.current.split(' ');
      switch (message.first) {
        case 'attach':
          if (fake != null) {
            check(
              !fake.connected && fake.active == message[1],
              'Invalid controller',
            );
            fake.connected = true;
          }
          await timer.verify(paused: false);
        case 'pointer' || 'space':
          await timer.input(message.first);
        case 'paused':
          check(fake?.connected != true, 'Controller survived detach');
          await timer.verify(paused: true);
        case 'stopped':
          if (fake != null) {
            check(
              fake.issued.length == 3 && !fake.connected && fake.active == null,
              'Final grant survived stop',
            );
          } else {
            await timer.input('space');
          }
          await timer.stopped();
        default:
          throw StateError('Unknown control message');
      }
      stdout.writeln(message.first);
    }
  } finally {
    await input.cancel();
    agent.kill(ProcessSignal.sigterm);
    try {
      check(
        await agent.exitCode.timeout(const Duration(seconds: 12)) == 0,
        'Agent did not shut down',
      );
    } finally {
      await http?.close(force: true);
    }
  }
}
