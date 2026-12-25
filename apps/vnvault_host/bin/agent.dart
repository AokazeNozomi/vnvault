import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_host/heartbeat.dart';
import 'package:vnvault_host/linux_game.dart';
import 'package:vnvault_host/save_recovery.dart';
import 'package:vnvault_host/selkies_display.dart';
import 'package:vnvault_host/session.dart';
import 'package:vnvault_host/src/agent_watchdog.dart' as guard;
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show Client, ClientAuthKeyProvider;

String _env(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Configure $name');
  return value;
}

Future<void> main(List<String> args) async {
  if (args.firstOrNull == supervisorFlag) return superviseGame(args.sublist(1));
  if (args.firstOrNull == guard.watchdogFlag) return guard.main();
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
  final recoveryPath = Platform.environment['HOST_SAVE_RECOVERY_DIR'];
  final host = _env('HOST_ID');
  final recovery = recoveryPath == null
      ? null
      : await SaveRecovery.open(recoveryPath, host, paths.values);
  final port = int.parse(Platform.environment['SELKIES_PORT'] ?? '8080');
  final master = _env('SELKIES_MASTER_TOKEN');
  final agent = Agent(
    Client(endpoint.toString())
      ..authKeyProvider = _AgentKey(_env('HOST_AGENT_KEY')),
    host,
    _env('HOST_SECRET'),
    paths,
    allowed,
    SelkiesDisplay(port, master),
    guard.AgentWatchdog(port, master),
    recovery,
  );
  if (agent.idleLimit <= Duration.zero) {
    throw StateError('HOST_IDLE_MINUTES must be positive');
  }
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
    this.watchdog,
    this.recovery,
  );
  final Client client;
  final Map<int, String> paths;
  final String id, secret;
  final Map<int, HostedTitle> titles;
  final SelkiesDisplay display;
  final guard.AgentWatchdog watchdog;
  final SaveRecovery? recovery;
  SaveSync? _sync;
  bool exiting = false;
  bool _finished = false;
  LinuxGame? _game;
  Session? _session;
  int? _entry;
  Map<String, dynamic> get _assignment => {
    'state': _session?.state.name ?? 'idle',
    'entryId': _entry,
  };
  final idleLimit = Duration(
    minutes: int.parse(Platform.environment['HOST_IDLE_MINUTES'] ?? '120'),
  );

  Future<Map<String, dynamic>> _poll(
    Map<String, dynamic> response, {
    Map<String, dynamic>? pending,
  }) async {
    final started = guard.requestStartMs();
    final result = await client.hostAgent
        .poll(id, jsonEncode({'secret': secret, ..._assignment, ...response}))
        .timeout(const Duration(seconds: 5));
    final command = jsonDecode(result) as Map<String, dynamic>;
    if (pending != null &&
        (command.length != pending.length ||
            pending.keys.any((key) => command[key] != pending[key]))) {
      throw StateError('Broker no longer owns this command');
    }
    // Only an ordinary acknowledgement, the initial launch or a verified
    // repeat of in-flight work can renew. Never credit an orphan or a newly
    // queued operation against the preceding command's lease.
    if (command['command'] != 'orphan' &&
        (command.isEmpty ||
            pending != null ||
            _game == null && command['action'] == 'start')) {
      await watchdog.acknowledged(started);
    }
    return command;
  }

  Future<Map<String, dynamic>> _execute(Map<String, dynamic> cmd) async {
    final ack = cmd['command'] as String;
    final action = cmd['action'];
    final entry = cmd['entryId'] as int;
    if (action == 'stop') {
      final orphan = ack == 'orphan' && entry == 0;
      if (!orphan && entry != _entry) return {'ack': ack, 'failed': true};
      // A restarted broker has no active write grant. Preserve the local save
      // and reconcile it with the next authorized beforeLaunch.
      await _stop(save: !orphan);
      return {'ack': ack};
    }
    if (action == 'start') {
      final title = titles[entry];
      if (_game != null ||
          title == null ||
          !await File(title.command.first).exists()) {
        return {'ack': ack, 'failed': true};
      }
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
          await (recovery?.beforeLaunch(sync) ?? sync.beforeLaunch());
        } on SaveConflict {
          stderr.writeln(
            'Save conflict preserved. Review the current revision and '
            'the host recovery directory before retrying.',
          );
          return {'ack': ack, 'failed': true};
        }
        _sync = sync;
      }
      await watchdog.arm();
      // A prior service failure can leave an old controller on the dedicated
      // display. Clear it only for a configured, broker-authorized game.
      await display.replaceToken(null);
      final game = await LinuxGame.start(
        title.command,
        environment: title.environment,
        workingDirectory: title.directory,
        onSpawned: (worker) {
          _game = worker;
          return watchdog.supervise(worker.supervisorPid);
        },
      );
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
      try {
        final token = await session.attach(
          prepareDisplay: () =>
              display.selectTransport(webRtc: cmd['webRtc'] == true),
        );
        return {'ack': ack, 'token': token};
      } catch (_) {
        await session.detach();
        return {'ack': ack, 'failed': true};
      }
    }
    return {'ack': ack, 'failed': true};
  }

  Future<void> run() async {
    await watchdog.start();
    var report = <String, dynamic>{};
    while (!exiting) {
      if (_finished || _session?.idleExpired(idleLimit) == true) {
        final pending = _assignment;
        report = await finishWithHeartbeat(
          entry: _entry!,
          finish: _stop,
          poll: () => _poll(pending),
        );
      } else if (report.isEmpty) {
        // Send the grant to the broker before checking for a new viewer.
        await _session?.poll();
      }
      final cmd = await _poll(report);
      if (exiting) break;
      report = {};
      if (cmd.isNotEmpty) {
        // The broker accepts only stable states. Re-send the last accepted
        // one until the operation and its save transfers are complete.
        final pending = _assignment;
        report = await withCommandHeartbeat(() => _execute(cmd), () async {
          await _poll(pending, pending: cmd);
        });
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _stop({bool save = true}) async {
    final game = _game;
    final sync = _sync;
    var revoked = false;
    try {
      if (watchdog.armed) {
        await display.replaceToken(null);
        revoked = true;
      }
    } finally {
      // Keep the cached failure from LinuxGame.stop() visible to close().
      // A failed worker must never become a successful empty shutdown.
      await game?.stop();
      _finished = false;
      _game = null;
      _entry = null;
      _session = null;
      _sync = null;
      try {
        if (revoked) await watchdog.release();
      } finally {
        // A failed watchdog cannot veto a confirmed game exit's last save.
        if (save && game != null && sync != null) {
          try {
            await sync.afterExit();
          } on SaveConflict {
            stderr.writeln(
              'Save conflict preserved. Choose a revision before restarting.',
            );
          }
        }
      }
    }
  }

  Future<void> close() async {
    try {
      await _stop();
    } finally {
      client.close();
      display.close();
      await watchdog.close();
    }
  }
}
