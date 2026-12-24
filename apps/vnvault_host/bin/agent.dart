import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_host/linux_game.dart';
import 'package:vnvault_host/selkies_display.dart';
import 'package:vnvault_host/session.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show Client, ClientAuthKeyProvider;

String _env(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Configure $name');
  return value;
}

Future<void> main() async {
  final endpoint = Uri.parse(_env('RPC_BASE'));
  if (!endpoint.path.endsWith('/') ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      !(endpoint.scheme == 'https' ||
          endpoint.scheme == 'http' &&
              {'127.0.0.1', '::1'}.contains(endpoint.host))) {
    throw StateError('Use a trusted HTTPS RPC base URL ending in /');
  }
  final allowed =
      (jsonDecode(
        await File(_env('HOST_TITLES')).readAsString(),
      ) as Map<String, dynamic>).map(
        (id, value) => MapEntry(int.parse(id), HostedTitle.parse(value)),
      );
  final paths =
      (jsonDecode(Platform.environment['HOST_SAVE_PATHS'] ?? '{}')
              as Map<String, dynamic>)
          .map((key, value) => MapEntry(int.parse(key), value as String));
  for (final path in paths.values) {
    if (!path.startsWith('/') ||
        path == '/' ||
        !await Directory(path).exists()) {
      throw StateError('Invalid HOST_SAVE_PATHS game directory');
    }
  }
  final display = SelkiesDisplay(
    int.parse(Platform.environment['SELKIES_PORT'] ?? '8080'),
    _env('SELKIES_MASTER_TOKEN'),
  );
  final agent = Agent(
    Client(endpoint.toString())
      ..authKeyProvider = _AgentKey(_env('HOST_AGENT_KEY')),
    _env('HOST_ID'),
    _env('HOST_SECRET'),
    paths,
    allowed,
    display,
  );
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) {
        agent.exiting = true;
      }),
  ];
  try {
    await agent.run();
  } finally {
    for (final sub in signals) {
      await sub.cancel();
    }
    await agent.close();
  }
}

class _AgentKey implements ClientAuthKeyProvider {
  _AgentKey(this.value);
  final String value;

  @override
  Future<String?> get authHeaderValue async => 'Bearer $value';
}

class Agent {
  Agent(
    this.client,
    this.id,
    this.secret,
    this.paths,
    this.titles,
    this.display,
  );
  final Client client;
  final Map<int, String> paths;
  final String id, secret;
  final Map<int, HostedTitle> titles;
  final SelkiesDisplay display;
  SaveSync? _sync;
  bool exiting = false;
  bool _finished = false;
  LinuxGame? _game;
  Session? _session;
  int? _entry;
  final _idle = Stopwatch();
  final idleLimit = Duration(
    minutes: int.parse(Platform.environment['HOST_IDLE_MINUTES'] ?? '120'),
  );

  Future<Map<String, dynamic>> _poll(Map<String, dynamic> response) async {
    final result = await client.hostAgent.poll(
      id,
      jsonEncode({
        'secret': secret,
        'state': _session?.state.name ?? 'idle',
        'entryId': _entry,
        ...response,
      }),
    );
    return jsonDecode(result) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _execute(Map<String, dynamic> cmd) async {
    final ack = cmd['command'] as String;
    final action = cmd['action'];
    final entry = cmd['entryId'] as int;
    if (action == 'stop') {
      await _stop();
      return {'ack': ack};
    }
    if (action == 'start' && _game == null && titles.containsKey(entry)) {
      final title = titles[entry]!;
      if (paths[entry] case final String directory) {
        final sync = SaveSync.withRequest(
          (game, request) => client.hostAgent.sync(id, secret, game, request),
          entry,
          directory,
          profile: '${client.host}|$id',
          prefix: title.environment['WINEPREFIX'],
          title: title.label,
        );
        try {
          await sync.beforeLaunch();
        } on SaveConflict {
          return {'ack': ack, 'failed': true};
        }
        _sync = sync;
      }
      final game = await LinuxGame.start(
        title.command,
        environment: title.environment,
        workingDirectory: title.directory,
      );
      _game = game;
      _session = Session(display, game);
      _entry = entry;
      unawaited(
        game.exitCode.then((_) {
          if (identical(_game, game)) _finished = true;
        }),
      );
    }
    final session = _session;
    if (entry != _entry || session == null) return {'ack': ack, 'failed': true};
    if (action == 'detach') {
      await session.detach();
      return {'ack': ack};
    }
    if (action == 'start' || action == 'resume') {
      await session.detach();
      try {
        await display.selectTransport(webRtc: cmd['webRtc'] == true);
        final token = await session.attach();
        return {'ack': ack, 'token': token};
      } catch (_) {
        await session.detach();
        return {'ack': ack, 'failed': true};
      }
    }
    return {'ack': ack, 'failed': true};
  }

  Future<void> run() async {
    await display.replaceToken(null);
    var report = <String, dynamic>{};
    while (!exiting) {
      if (_finished) await _stop();
      await _session?.poll();
      if (_session?.state == SessionState.suspended) {
        if (!_idle.isRunning) _idle.start();
        if (_idle.elapsed >= idleLimit) await _stop();
      } else {
        _idle
          ..stop()
          ..reset();
      }
      final cmd = await _poll(report).timeout(const Duration(seconds: 5));
      report = {};
      if (cmd.isNotEmpty) {
        report = await _execute(cmd);
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _stop() async {
    final game = _game;
    _finished = false;
    _game = null;
    _entry = null;
    _session = null;
    try {
      await display.replaceToken(null);
    } finally {
      await game?.stop();
    }
    final sync = _sync;
    _sync = null;
    if (game != null && sync != null) {
      try {
        await sync.afterExit();
      } on SaveConflict {
        stderr.writeln(
          'Save conflict preserved. Choose a revision before restarting.',
        );
      }
    }
  }

  Future<void> close() async {
    try {
      await _stop();
    } finally {
      client.close();
      display.close();
    }
  }
}
