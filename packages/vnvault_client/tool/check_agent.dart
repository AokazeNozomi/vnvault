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
  final player = Client(base)..authKeyProvider = _Key();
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
  unawaited(agent.stderr.drain<void>());
  Future<Map<String, dynamic>> command(String op) async =>
      jsonDecode(await player.play.control('test', 1, op))
          as Map<String, dynamic>;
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
    final second = await command('resume:webrtc');
    if (mode != 'webrtc' ||
        grant != second['token'] ||
        grant == first['token']) {
      throw StateError('Resume failed');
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
      'Managed Linux process suspended, resumed on a new transport, saved and exited.',
    );
  } finally {
    agent.kill();
    await agent.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        agent.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    player.close();
    await display.close(force: true);
    await root.delete(recursive: true);
  }
}
