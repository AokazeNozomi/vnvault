// Run only in the disposable Linux server check. Simulate the display control
// API while exercising real process suspension, the broker and save transfers.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_client/vnvault_client.dart';

class _Key implements ClientAuthKeyProvider {
  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment['API_KEY']!}';
}

Future<void> waitUntil(FutureOr<bool> Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Timed out waiting for agent transition');
}

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('agent-');
  final display = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var viewer = false;
  var mode = 'websockets';
  String? grant;
  final key = Platform.environment['HOST_SECRET']!;
  display.listen((req) async {
    final body = await utf8.decoder.bind(req).join();
    final data = body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final response = req.response;
    if (req.headers.value(HttpHeaders.authorizationHeader) != 'Bearer $key') {
      response.statusCode = 401;
    } else {
      final output = <String, Object?>{};
      switch (req.uri.path) {
        case '/api/tokens':
          grant = data.keys.firstOrNull;
          viewer = false;
        case '/api/sessions':
          output['sessions'] = [
            if (viewer) {'role': 'controller', 'id': 'client'},
          ];
        case '/api/status':
          output.addAll({
            'current_mode': mode,
            'enable_dual_mode': true,
            'available_modes': ['websockets', 'webrtc'],
          });
        case '/api/switch':
          mode = data['mode'] as String;
          output.addAll({'status': 'success', 'mode': mode});
        default:
          response.statusCode = 404;
      }
      response.write(jsonEncode(output));
    }
    await response.close();
  });
  final titles = File('${root.path}/titles.json');
  final pid = File('${root.path}/pid');
  final save = File('${root.path}/Saves/progress');
  await titles.writeAsString(
    jsonEncode({
      '1': [
        '/bin/sh',
        '-c',
        r'echo $$ > "$1/pid"; mkdir -p "$1/Saves"; echo progress > "$1/Saves/progress"; exec /bin/sleep 300',
        'game',
        root.path,
      ],
    }),
  );
  const base = 'http://127.0.0.1:8080/';
  Client controller() =>
      Client(base, connectionTimeout: const Duration(seconds: 130))
        ..authKeyProvider = _Key();
  final player = controller();
  final other = controller();
  final agent = await Process.start(
    '/tmp/vnvault-agent',
    [],
    environment: {
      'RPC_BASE': base,
      'HOST_ID': 'test',
      'HOST_TITLES': titles.path,
      'HOST_SAVE_PATHS': jsonEncode({'1': root.path}),
      'SELKIES_MASTER_TOKEN': key,
      'SELKIES_PORT': '${display.port}',
    },
  );
  unawaited(agent.stdout.drain<void>());
  // Keep the first source frame for CI diagnostics.
  // Raw errors can contain host credentials and temporary paths.
  final diagnostics = agent.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .where((line) => line.startsWith('#0 '))
      .map(
        (line) =>
            RegExp(r'package:vnvault_host/[a-z_./]+\.dart:\d+')
                .firstMatch(line)
                ?.group(0),
      )
      .where((line) => line != null)
      .toList();
  Future<Map<String, dynamic>> command(String op, {Client? from}) async {
    final play = (from ?? player).play;
    if (op != 'start' && !op.startsWith('detach:')) {
      final listed = jsonDecode(await play.hosts()) as List<dynamic>;
      final host = listed.cast<Map<String, dynamic>>().singleWhere(
        (row) => row['id'] == 'test',
      );
      op = '$op:${host['generation'] as String}';
    }
    return jsonDecode(await play.control('test', 1, op))
        as Map<String, dynamic>;
  }

  try {
    await waitUntil(
      () async => (await player.play.hosts()).contains('"online":true'),
    );
    Future<String> history() => player.save.sync(1, '{"op":"history"}');
    final previous = await history();
    final first = await command('start');
    if (grant == null || first['token'] != grant || await pid.exists()) {
      throw StateError('Start failed');
    }
    viewer = true;
    await waitUntil(save.exists);
    final process = int.parse((await pid.readAsString()).trim());
    final status = File('/proc/$process/status');
    await command('detach:${first['lease']}');
    if (grant != null ||
        !(await status.readAsString()).contains('T (stopped)')) {
      throw StateError('Detached game was not stopped');
    }
    final second = await command('resume:webrtc', from: other);
    if (mode != 'webrtc' ||
        grant != second['token'] ||
        grant == first['token']) {
      throw StateError('Resume failed');
    }
    viewer = true;
    await waitUntil(
      () async => !(await status.readAsString()).contains('T (stopped)'),
    );
    final stale = await command('detach:${first['lease']}');
    if (stale['state'] != 'superseded' || grant != second['token']) {
      throw StateError('A stale client interrupted the new controller');
    }
    await command('detach:${second['lease']}', from: other);
    if (grant != null ||
        !(await status.readAsString()).contains('T (stopped)')) {
      throw StateError('Second client failed to pause');
    }
    final third = await command('resume');
    if (mode != 'websockets' ||
        grant != third['token'] ||
        grant == second['token'] ||
        int.parse((await pid.readAsString()).trim()) != process) {
      throw StateError('Reverse handoff failed');
    }
    viewer = true;
    await waitUntil(
      () async => !(await status.readAsString()).contains('T (stopped)'),
    );
    await command('stop');
    await waitUntil(() async => !await status.exists());
    if (grant != null) throw StateError('Stale controller');
    final current = await history();
    if (previous == current || !current.contains('"current":true')) {
      throw StateError('Hosted save missing');
    }
    stdout.writeln(
      'Two clients handed off the same process both ways, rejected a stale '
      'disconnect, saved and exited.',
    );
  } catch (_) {
    stderr.writeln(
      'Agent check failed in $mode with viewer=$viewer and grant=${grant != null}.',
    );
    rethrow;
  } finally {
    agent.kill();
    await agent.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        agent.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    for (final frame in await diagnostics) {
      stderr.writeln('Agent error in $frame');
    }
    player.close();
    other.close();
    await display.close(force: true);
    await root.delete(recursive: true);
  }
}
