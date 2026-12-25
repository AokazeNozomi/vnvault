// Windows, a Steam Deck over SSH and a Linux host. Every game file, account
// and database is disposable. This probe cannot target a production service.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:serverpod_client/serverpod_client.dart'
    show ServerpodClientException;
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/vnvault_client.dart';

part 'src/host_handoff.dart';
part 'src/display_handoff.dart';

const _port = 8080;
const _host = 'fixture';

void _check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

String _random() {
  final random = Random.secure();
  return base64Url.encode(List.generate(36, (_) => random.nextInt(256)));
}

class _Key implements ClientAuthKeyProvider {
  _Key(this.key);
  final String key;
  @override
  Future<String?> get authHeaderValue async => 'Bearer $key';
}

Client _client(int port, String key) => Client(
  'http://127.0.0.1:$port/',
  // A hosted start or stop can include save transfers and cleanup.
  connectionTimeout: const Duration(seconds: 130),
)..authKeyProvider = _Key(key);

// Force more than one transfer block. Verify bytes, not just server metadata.
File _slot(Directory game) => File(p.join(game.path, 'Saves', 'slot01.dat'));
String _content(String stage) => '$stage\n${'あ' * 6000}';

Future<void> _write(Directory game, String stage) async {
  final slot = _slot(game);
  await slot.parent.create(recursive: true);
  await slot.writeAsString(_content(stage), flush: true);
}

Future<void> _verify(Directory game, String stage) async {
  _check(
    await _slot(game).readAsString() == _content(stage),
    'Wrong local save for $stage',
  );
}

Future<void> _advance(
  SaveSync sync,
  Directory game,
  String from,
  String to,
) async {
  await sync.beforeLaunch();
  await _verify(game, from);
  await _write(game, to);
  _check(
    (await sync.afterExit())?.current == true,
    'Save promotion failed for $to',
  );
}

String _receive() =>
    stdin.readLineSync() ?? (throw StateError('Peer disconnected'));

Future<void> _deck(Directory game, int port) async {
  stdout.writeln('ready');
  await stdout.flush();
  final player = _client(port, _receive());
  final sync = SaveSync(player, 1, game.path);
  try {
    await _advance(sync, game, 'windows', 'deck');
    stdout.writeln('deck');
    await stdout.flush();
    var next = _receive();
    if (next == 'resume') {
      await _resumeOnDeck(player);
      next = _receive();
    }
    _check(next == 'continue', 'Unexpected sequence');
    await _advance(sync, game, 'linux', 'deck-offline');
    stdout.writeln('deck-offline');
    await stdout.flush();
    _check(_receive() == 'interrupt', 'Unexpected retry');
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
      profile: '${player.host}|default',
    );
    await unstable.beforeLaunch();
    await _verify(game, 'windows-offline');
    await _write(game, 'retry');
    try {
      await unstable.afterExit();
      throw StateError('Interruption was missed');
    } on SocketException {
      await _verify(game, 'retry');
    }
    stdout.writeln('interrupted');
    await stdout.flush();
    _check(_receive() == 'retry', 'Retry not requested');
    _check(
      (await sync.beforeLaunch())?.current == true,
      'Retry did not commit',
    );
    await _verify(game, 'retry');
    await sync.afterExit();
    stdout.writeln('retried');
  } finally {
    player.close();
  }
}

// Exercise the real host-only save endpoint. A synthetic display acknowledges
// start and stop. The full process and video checks run separately.
Future<void> _linux(Directory game) async {
  final agent = _client(_port, _receive());
  final secret = _receive();
  Future<Map<String, dynamic>> poll(String state, {String? ack}) async {
    final response = await agent.hostAgent.poll(
      _host,
      jsonEncode({
        'secret': secret,
        'state': state,
        if (state != 'idle') 'entryId': 1,
        'ack': ?ack,
        if (state == 'waiting' && ack != null) 'token': _random(),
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
      (id, request) => agent.hostAgent.sync(_host, secret, id, request),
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

class _Peer {
  _Peer(this.process)
    : output = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    unawaited(process.stderr.drain<void>());
  }
  final Process process;
  final StreamIterator<String> output;
  Future<void> expect(String message) async {
    final next = await output.moveNext().timeout(
      const Duration(seconds: 150),
      onTimeout: () => throw TimeoutException('Peer timed out at $message'),
    );
    if (!next || output.current != message) {
      final type =
          next && RegExp(r'^failed [A-Za-z_]+$').hasMatch(output.current)
          ? output.current
          : 'disconnected';
      throw StateError('Peer $type at $message');
    }
  }

  Future<void> finish() async {
    await process.stdin.close();
    _check(
      await process.exitCode.timeout(const Duration(seconds: 30)) == 0,
      'Peer exited with an error',
    );
  }

  Future<void> close() async {
    try {
      await process.stdin.close();
    } on IOException {
      // The peer may already be gone.
    }
    await output.cancel();
    await process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
  }
}

Future<String> _docker(List<String> args, {Map<String, String>? env}) async {
  final result = await Process.run('docker', args, environment: env);
  if (result.exitCode != 0) {
    throw StateError('Docker ${args.first} failed. ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

Future<File> _buildWorker(Directory temp) async {
  final source = Directory('packages/vnvault_client');
  final metadata = await File(p.join(source.path, 'pubspec.yaml'))
      .readAsString();
  await File(p.join(temp.path, 'pubspec.yaml'))
      .writeAsString(metadata.replaceFirst('resolution: workspace', ''));
  await Directory(p.join(temp.path, 'src')).create();
  for (final file in [
    'check_save_handoff.dart',
    'src/host_handoff.dart',
    'src/display_handoff.dart',
  ]) {
    await File(p.join(source.path, 'tool', file)).copy(p.join(temp.path, file));
  }
  final lib = Directory(p.join(source.path, 'lib'));
  await _docker([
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

Future<_Peer> _startDeck(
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
  final peer = _Peer(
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
  _Peer deck,
  SaveSync local,
  _SecureDisplay? display,
  int port,
) async {
  final host = display != null
      ? await display.launch(port)
      : _Peer(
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
      await _liveHandoff(client, host, deck, local, display);
      await host.finish();
      completed = true;
      return;
    }
    await host.expect('registered');
    await client.play.control(_host, 1, 'start');
    await host.expect('linux');
    final active = (jsonDecode(await client.play.hosts()) as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .singleWhere((row) => row['id'] == _host);
    _check(
      active['entryId'] == 1 && active['state'] == 'waiting',
      'Lost host assignment',
    );
    final generation = active['generation'] as String?;
    await client.play.control(
      _host,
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
  _SecureDisplay? display,
  String host,
  String? address,
  String server,
  int port,
  String key,
  String agentKey,
  String secret,
) async {
  final client = _client(port, key);
  try {
    final local = SaveSync(client, 1, game.path);
    _check(await local.beforeLaunch() == null, 'Expected a clean database');
    await _write(game, 'windows');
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
      await _verify(game, 'linux');
      stdout.writeln('PASS Windows → Deck → Linux host agent API → Windows');
      final reviewed = await local.history();
      await _write(game, 'windows-offline');
      deck.process.stdin.writeln('continue');
      await deck.expect('deck-offline');
      final deckSave = (await local.history()).singleWhere((v) => v.current);
      try {
        await local.afterExit();
        throw StateError('Unexpected promotion of stale save');
      } on SaveConflict catch (error) {
        _check(error.preserved?.conflict == true, 'Conflict was not preserved');
      }
      try {
        await local.keepLocal(reviewedHistory: reviewed);
        throw StateError('Stale confirmation was accepted');
      } on SaveConflict {
        await _verify(game, 'windows-offline');
      }
      final versions = await local.history();
      final branch = versions.singleWhere((v) => v.conflict);
      _check(
        versions.singleWhere((v) => v.current).id == deckSave.id,
        'Lost head',
      );
      final promoted = await local.restore(
        branch.id,
        reviewedHistory: versions,
      );
      deck.process.stdin.writeln('interrupt');
      await deck.expect('interrupted');
      _check(
        (await local.history()).singleWhere((v) => v.current).id == promoted.id,
        'An interrupted upload became visible',
      );
      deck.process.stdin.writeln('retry');
      await deck.expect('retried');
      await deck.finish();
      await local.beforeLaunch();
      await _verify(game, 'retry');
      await local.afterExit();
      await local.restore(deckSave.id);
      await _verify(game, 'deck-offline');
      await local.restore(branch.id);
      await _verify(game, 'windows-offline');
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
    _check(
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
  final image = await _docker([
    'image',
    'inspect',
    args.first,
    '--format',
    '{{.Id}}',
  ]);
  stdout.writeln('Testing $image');
  final display = viewers.isEmpty
      ? null
      : await _SecureDisplay.prepare(
          root,
          viewers[0],
          viewers[1],
          args[1],
          args.length == 3 ? args.last : null,
        );
  final binary = live ? await _buildAgent(root) : null;
  final worker = await _buildWorker(root);
  stdout.writeln('Built the Linux participant. Starting disposable services.');
  final network = 'vnv-save-${_random().substring(0, 12).toLowerCase()}';
  final db = '$network-db';
  final server = '$network-server';
  final key = _random(),
      agent = _random(),
      secret = _random(),
      password = _random();
  await _docker(['network', 'create', network]);
  try {
    await _docker(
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
        final status = await _docker([
          'exec',
          db,
          'sh',
          '-c',
          'pg_isready -q -h 127.0.0.1 -U vnvault && echo ready || echo waiting',
        ]);
        if (status == 'ready') break;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await _docker(
        [
          'run',
          '--detach',
          '--name',
          server,
          '--network',
          network,
          '--publish',
          '127.0.0.1::$_port',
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
            base64Url.decode(_random()).sublist(0, 32),
          ),
          'HOST_AGENT_KEY': agent,
          'VNV_HOSTS': jsonEncode([
            {
              'id': _host,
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
          final log = await _docker(['logs', server]);
          if (log.contains('Library scan complete (1 candidates)')) {
            final port = int.parse(
              (await _docker(['port', server, '$_port/tcp'])).split(':').last,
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
          if (await _docker([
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
        await _docker(['rm', '--force', server]);
      }
    } finally {
      await _docker(['rm', '--force', db]);
    }
  } finally {
    await _docker(['network', 'rm', network]);
  }
}

Future<void> main(List<String> args) async {
  if (Platform.isLinux && args.firstOrNull == '--timer') {
    return _timerGame(Directory(args[1]));
  }
  final root = await Directory.systemTemp.createTemp('vnvault-save-');
  try {
    if (Platform.isLinux && args.firstOrNull == '--deck') {
      await _deck(root, int.parse(args.last));
    } else if (Platform.isLinux && args.firstOrNull == '--host') {
      await _linux(root);
    } else if (Platform.isLinux && args.firstOrNull == '--live-agent') {
      await _agentFixture(root);
    } else if (Platform.isLinux && args.firstOrNull == '--secure-agent') {
      await _agentFixture(root, display: args);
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
