// Windows, a Steam Deck over SSH and a Linux host. Every game file, account
// and database is disposable. This probe cannot target a production service.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/vnvault_client.dart';

import 'src/display_handoff.dart';
import 'src/handoff_common.dart';
import 'src/host_handoff.dart';

Future<void> _advance(
  SaveSync sync,
  Directory game,
  String from,
  String to,
) async {
  await sync.beforeLaunch();
  await verifySave(game, from);
  await writeSave(game, to);
  check(
    (await sync.afterExit())?.current == true,
    'Save promotion failed for $to',
  );
}

Future<void> _deck(Directory game, int port) async {
  stdout.writeln('ready');
  await stdout.flush();
  final player = handoffClient(port, receiveLine());
  final sync = SaveSync(player, 1, game.path);
  try {
    await _advance(sync, game, 'windows', 'deck');
    stdout.writeln('deck');
    await stdout.flush();
    var next = receiveLine();
    if (next == 'resume') {
      await resumeOnDeck(player);
      next = receiveLine();
    }
    check(next == 'continue', 'Unexpected sequence');
    await _advance(sync, game, 'linux', 'deck-offline');
    stdout.writeln('deck-offline');
    await stdout.flush();
    check(receiveLine() == 'interrupt', 'Unexpected retry');
    final unstable = SaveSync.withRequest(
      (id, request) async {
        final op = jsonDecode(request) as Map<String, dynamic>;
        if (op['op'] == 'write' && op['part'] == 1) {
          throw const SocketException('Deliberate interruption');
        }
        return player.save.sync(id, request);
      },
      1,
      game.path,
      config: SaveSyncConfig(profile: '${player.host}|default'),
    );
    await unstable.beforeLaunch();
    await verifySave(game, 'windows-offline');
    await writeSave(game, 'retry');
    try {
      await unstable.afterExit();
      throw StateError('Interruption was missed');
    } on SocketException {
      await verifySave(game, 'retry');
    }
    stdout.writeln('interrupted');
    await stdout.flush();
    check(receiveLine() == 'retry', 'Retry not requested');
    check((await sync.beforeLaunch())?.current == true, 'Retry did not commit');
    await verifySave(game, 'retry');
    await sync.afterExit();
    stdout.writeln('retried');
  } finally {
    player.close();
  }
}

// Exercise the real host-only save endpoint. A synthetic display acknowledges
// start and stop. The full process and video checks run separately.
Future<void> _linux(Directory game) async {
  final agent = handoffClient(handoffPort, receiveLine());
  final secret = receiveLine();
  Future<Map<String, dynamic>> poll(String state, {String? ack}) async {
    final response = await agent.hostAgent.poll(
      handoffHost,
      jsonEncode({
        'secret': secret,
        'state': state,
        if (state != 'idle') 'entryId': 1,
        'ack': ?ack,
        if (state == 'waiting' && ack != null) 'token': randomToken(),
      }),
    );
    return jsonDecode(response) as Map<String, dynamic>;
  }

  Future<void> accept(String action, String from, String to) async {
    for (var i = 0; i < 100; i++) {
      final next = await poll(from);
      if (next['action'] == action && next['entryId'] == 1) {
        await poll(to, ack: next['command'] as String);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw StateError('Host never received $action');
  }

  try {
    await poll('idle');
    stdout.writeln('registered');
    await accept('start', 'idle', 'waiting');
    final sync = SaveSync.withRequest(
      (id, request) => agent.hostAgent.sync(handoffHost, secret, id, request),
      1,
      game.path,
    );
    await _advance(sync, game, 'deck', 'linux');
    stdout.writeln('linux');
    await accept('stop', 'waiting', 'idle');
  } finally {
    agent.close();
  }
}

Future<File> _buildWorker(Directory temp) async {
  final clientPackage = Directory('packages/vnvault_client');
  final metadata = await File(p.join(clientPackage.path, 'pubspec.yaml'))
      .readAsString();
  await File(p.join(temp.path, 'pubspec.yaml'))
      .writeAsString(metadata.replaceFirst('resolution: workspace', ''));
  await Directory(p.join(temp.path, 'src')).create();
  for (final file in [
    'check_save_handoff.dart',
    'src/handoff_common.dart',
    'src/host_handoff.dart',
    'src/display_handoff.dart',
  ]) {
    await File(p.join('tool/save_handoff', file)).copy(p.join(temp.path, file));
  }
  final lib = Directory(p.join(clientPackage.path, 'lib'));
  await runDocker([
    'run',
    '--rm',
    '-v',
    '${temp.path}:/probe',
    '-v',
    '${lib.absolute.path}:/probe/lib:ro',
    '-w',
    '/probe',
    'dart:3.14.0-sdk',
    'sh',
    '-ec',
    'dart pub get --no-example && dart compile exe check_save_handoff.dart -o participant',
  ]);
  return File(p.join(temp.path, 'participant'));
}

Future<HandoffPeer> _startDeck(
  File worker,
  String host,
  String? address,
  int port,
) async {
  final remotePort = 49152 + Random.secure().nextInt(16384);
  final checksum = await sha256.bind(worker.openRead()).first;
  final install =
      r'''
set -eu
root=$(mktemp -d /tmp/vnvault-save-XXXXXXXX)
trap 'rm -f -- "$root/participant"; rmdir -- "$root"' EXIT
cd "$root"
head -c @size > participant
printf '%s  participant\n' @checksum | sha256sum --check --status
chmod 700 participant
./participant --deck @port
'''
          .replaceFirst('@size', '${await worker.length()}')
          .replaceFirst('@checksum', checksum.toString())
          .replaceFirst('@port', '$remotePort');
  final peer = HandoffPeer(
    await Process.start('ssh', [
      '-T',
      '-C',
      '-o',
      'BatchMode=yes',
      '-o',
      'StrictHostKeyChecking=yes',
      '-o',
      'ConnectTimeout=20',
      '-o',
      'ExitOnForwardFailure=yes',
      if (address != null) ...[
        '-o',
        'HostKeyAlias=$host',
        '-o',
        'HostName=$address',
      ],
      '-R',
      '127.0.0.1:$remotePort:127.0.0.1:$port',
      host,
      install,
    ]),
  );
  try {
    stdout.writeln('Transferring the Linux participant over SSH');
    await peer.process.stdin.addStream(worker.openRead());
    await peer.process.stdin.flush();
    await peer.expect('ready');
    return peer;
  } catch (_) {
    await peer.close();
    rethrow;
  }
}

Future<void> _runHost(
  String server,
  File worker,
  Client client,
  String agentKey,
  String secret,
  File? agent,
  HandoffPeer deck,
  SaveSync local,
  SecureDisplay? display,
  int port,
) async {
  final host = display != null
      ? await display.launch(port)
      : HandoffPeer(
          await Process.start('docker', [
            'run',
            '--rm',
            '-i',
            '--network',
            'container:$server',
            '--user',
            '1000:10000',
            '--read-only',
            '--tmpfs',
            '/tmp',
            '-v',
            '${worker.path}:/participant:ro',
            if (agent != null) ...['-v', '${agent.path}:/host-agent:ro'],
            '--entrypoint',
            '/participant',
            'dart:3.14.0-sdk',
            agent == null ? '--host' : '--live-agent',
          ]),
        );
  var completed = false;
  try {
    host.process.stdin
      ..writeln(agentKey)
      ..writeln(secret);
    if (agent != null) {
      await liveHandoff(client, host, deck, local, display);
      await host.finish();
      completed = true;
      return;
    }
    await host.expect('registered');
    await client.play.control(handoffHost, 1, 'start');
    await host.expect('linux');
    final active = (jsonDecode(await client.play.hosts()) as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .singleWhere((row) => row['id'] == handoffHost);
    check(
      active['entryId'] == 1 && active['state'] == 'waiting',
      'Lost host assignment',
    );
    final generation = active['generation'] as String?;
    await client.play.control(
      handoffHost,
      1,
      generation == null ? 'stop' : 'stop:$generation',
    );
    await host.finish();
  } finally {
    try {
      await display?.close(completed: completed);
    } finally {
      await host.close();
    }
  }
}

Future<void> _verifyJourney(
  Directory game,
  File worker,
  File? agent,
  SecureDisplay? display,
  String host,
  String? address,
  String server,
  int port,
  String key,
  String agentKey,
  String secret,
) async {
  final client = handoffClient(port, key);
  try {
    final local = SaveSync(client, 1, game.path);
    check(await local.beforeLaunch() == null, 'Expected a clean database');
    await writeSave(game, 'windows');
    await local.afterExit();
    final deck = await _startDeck(worker, host, address, port);
    try {
      deck.process.stdin.writeln(key);
      await deck.expect('deck');
      stdout.writeln('PASS Windows → Deck');
      await _runHost(
        server,
        worker,
        client,
        agentKey,
        secret,
        agent,
        deck,
        local,
        display,
        port,
      );
      await local.beforeLaunch();
      await verifySave(game, 'linux');
      stdout.writeln('PASS Windows → Deck → Linux host agent API → Windows');
      final reviewed = await local.history();
      await writeSave(game, 'windows-offline');
      deck.process.stdin.writeln('continue');
      await deck.expect('deck-offline');
      final deckSave = (await local.history()).singleWhere((v) => v.current);
      try {
        await local.afterExit();
        throw StateError('Unexpected promotion of stale save');
      } on SaveConflict catch (error) {
        check(error.preserved?.conflict == true, 'Conflict was not preserved');
      }
      try {
        await local.keepLocal(reviewedHistory: reviewed);
        throw StateError('Stale confirmation was accepted');
      } on SaveConflict {
        await verifySave(game, 'windows-offline');
      }
      final versions = await local.history();
      final branch = versions.singleWhere((v) => v.conflict);
      check(
        versions.singleWhere((v) => v.current).id == deckSave.id,
        'Lost head',
      );
      final promoted = await local.restore(
        branch.id,
        reviewedHistory: versions,
      );
      deck.process.stdin.writeln('interrupt');
      await deck.expect('interrupted');
      check(
        (await local.history()).singleWhere((v) => v.current).id == promoted.id,
        'An interrupted upload became visible',
      );
      deck.process.stdin.writeln('retry');
      await deck.expect('retried');
      await deck.finish();
      await local.beforeLaunch();
      await verifySave(game, 'retry');
      await local.afterExit();
      await local.restore(deckSave.id);
      await verifySave(game, 'deck-offline');
      await local.restore(branch.id);
      await verifySave(game, 'windows-offline');
      stdout.writeln(
        'PASS stale write, stale approval, interrupted upload, retry and both restores',
      );
    } finally {
      await deck.close();
    }
  } finally {
    client.close();
  }
}

Future<void> _run(Directory root, List<String> input) async {
  final args = [...input];
  final live = args.remove('--live-host');
  final index = args.indexOf('--selkies');
  final viewers = index < 0 ? <String>[] : args.sublist(index + 1);
  if (index >= 0) {
    check(
      live && viewers.length == 2,
      'Use --live-host --selkies with Linux executable and Deck observer paths',
    );
    args.removeRange(index, args.length);
  }
  if (!Platform.isWindows ||
      args.length < 2 ||
      args.length > 3 ||
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._/:@-]+$').hasMatch(args[0]) ||
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]+$').hasMatch(args[1]) ||
      (args.length == 3 && InternetAddress.tryParse(args.last) == null)) {
    throw ArgumentError(
      'Expected an image, SSH alias and optional address and --live-host on Windows',
    );
  }
  final image = await runDocker([
    'image',
    'inspect',
    args.first,
    '--format',
    '{{.Id}}',
  ]);
  stdout.writeln('Testing $image');
  final display = viewers.isEmpty
      ? null
      : await SecureDisplay.prepare(
          root,
          viewers[0],
          viewers[1],
          args[1],
          args.length == 3 ? args.last : null,
        );
  final binary = live ? await buildAgent(root) : null;
  final worker = await _buildWorker(root);
  stdout.writeln('Built the Linux participant. Starting disposable services.');
  final network = 'vnv-save-${randomToken().substring(0, 12).toLowerCase()}';
  final db = '$network-db';
  final server = '$network-server';
  final key = randomToken(),
      agent = randomToken(),
      secret = randomToken(),
      password = randomToken();
  await runDocker(['network', 'create', network]);
  try {
    await runDocker(
      [
        'run',
        '--detach',
        '--name',
        db,
        '--network',
        network,
        '--tmpfs',
        '/var/lib/postgresql/data',
        '-e',
        'POSTGRES_PASSWORD',
        '-e',
        'POSTGRES_DB=vnvault',
        '-e',
        'POSTGRES_USER=vnvault',
        'postgres:17.6-bookworm',
      ],
      env: {'POSTGRES_PASSWORD': password},
    );
    try {
      for (var i = 0; i < 30; i++) {
        final status = await runDocker([
          'exec',
          db,
          'sh',
          '-c',
          'pg_isready -q -h 127.0.0.1 -U vnvault && echo ready || echo waiting',
        ]);
        if (status == 'ready') break;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await runDocker(
        [
          'run',
          '--detach',
          '--name',
          server,
          '--network',
          network,
          '--publish',
          '127.0.0.1::$handoffPort',
          '-e',
          'API_KEY',
          '-e',
          'API_KEY_SCOPES=saves.write,sessions.control',
          '-e',
          'HOST_AGENT_KEY',
          '-e',
          'EXTENSION_SECRET_KEY',
          '-e',
          'VNV_HOSTS',
          '-e',
          'DB_HOST=$db',
          '-e',
          'DB_PASSWORD',
          '-e',
          'PUBLIC_BASE_URL=http://localhost:8082',
          '-e',
          'LIBRARY_ROOT=/data/library',
          '--entrypoint',
          '/bin/sh',
          image,
          '-ec',
          'mkdir -p /data/library/Example; echo fixture > /data/library/Example/game.exe; '
              'exec /opt/vnvault/bin/main --apply-migrations',
        ],
        env: {
          'API_KEY': key,
          'EXTENSION_SECRET_KEY': base64.encode(
            base64Url.decode(randomToken()).sublist(0, 32),
          ),
          'HOST_AGENT_KEY': agent,
          'VNV_HOSTS': jsonEncode([
            {
              'id': handoffHost,
              'name': 'Fixture',
              'owner': 'local-reader',
              'endpoint':
                  display?.endpoint ?? 'wss://example.invalid/api/websockets',
              'secret': secret,
            },
          ]),
          'DB_PASSWORD': password,
        },
      );
      try {
        for (var i = 0; i < 60; i++) {
          final log = await runDocker(['logs', server]);
          if (log.contains('Library scan complete (1 candidates)')) {
            final port = int.parse(
              (await runDocker(['port', server, '$handoffPort/tcp']))
                  .split(':')
                  .last,
            );
            await _verifyJourney(
              root,
              worker,
              binary,
              display,
              args[1],
              args.length == 3 ? args.last : null,
              server,
              port,
              key,
              agent,
              secret,
            );
            return;
          }
          if (await runDocker([
                'inspect',
                '--format',
                '{{.State.Running}}',
                server,
              ]) !=
              'true') {
            break;
          }
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        throw StateError('Server failed to index the disposable library');
      } finally {
        await runDocker(['rm', '--force', server]);
      }
    } finally {
      await runDocker(['rm', '--force', db]);
    }
  } finally {
    await runDocker(['network', 'rm', network]);
  }
}

Future<void> main(List<String> args) async {
  if (Platform.isLinux && args.firstOrNull == '--timer') {
    return runTimerGame(Directory(args[1]));
  }
  final root = await Directory.systemTemp.createTemp('vnvault-save-');
  try {
    if (Platform.isLinux && args.firstOrNull == '--deck') {
      await _deck(root, int.parse(args.last));
    } else if (Platform.isLinux && args.firstOrNull == '--host') {
      await _linux(root);
    } else if (Platform.isLinux && args.firstOrNull == '--live-agent') {
      await runAgentFixture(root);
    } else if (Platform.isLinux && args.firstOrNull == '--secure-agent') {
      await runAgentFixture(root, display: args);
    } else {
      await _run(root, args);
    }
  } on Object catch (error) {
    // Never return credentials or raw HTTP errors through the status pipe.
    if (Platform.isLinux) stdout.writeln('failed ${error.runtimeType}');
    rethrow;
  } finally {
    await root.delete(recursive: true);
  }
}
