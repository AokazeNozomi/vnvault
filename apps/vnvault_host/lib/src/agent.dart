import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_client/vnvault_client.dart' show Client;

import '../heartbeat.dart';
import '../linux_game.dart';
import '../save_recovery.dart';
import '../selkies_display.dart';
import '../session.dart';
import 'agent_watchdog.dart' as watchdog_lib;

typedef GameStarter = Future<ManagedGame> Function(
  List<String> command, {
  Map<String, String> environment,
  String? workingDirectory,
  Future<void> Function(SpawnedGame game)? onSpawned,
});

/// Static runtime configuration supplied by the CLI entrypoint.
final class AgentConfig {
  const AgentConfig({
    required this.id,
    required this.secret,
    required this.savePaths,
    required this.titles,
    this.idleLimit = const Duration(minutes: 120),
  });

  final String id;
  final String secret;
  final Map<int, String> savePaths;
  final Map<int, HostedTitle> titles;
  final Duration idleLimit;
}

/// Typed representation of a command issued by the host broker.
sealed class HostCommand {
  const HostCommand({required this.ack, required this.entryId});

  final String ack;
  final int entryId;

  static HostCommand? parse(Map<String, dynamic> data) {
    if (data.isEmpty) return null;
    final ack = data['command'] as String;
    final action = data['action'] as String;
    final entryId = data['entryId'] as int;
    final webRtc = data['webRtc'] == true;
    return switch (action) {
      'stop' when ack == 'orphan' && entryId == 0 => const OrphanStopCommand(),
      'stop' => StopCommand(ack: ack, entryId: entryId),
      'detach' => DetachCommand(ack: ack, entryId: entryId),
      'start' => StartCommand(ack: ack, entryId: entryId, webRtc: webRtc),
      'resume' => ResumeCommand(ack: ack, entryId: entryId, webRtc: webRtc),
      _ => throw FormatException('Unknown host command action: $action'),
    };
  }
}

final class OrphanStopCommand extends HostCommand {
  const OrphanStopCommand() : super(ack: 'orphan', entryId: 0);
}

final class StopCommand extends HostCommand {
  const StopCommand({required super.ack, required super.entryId});
}

final class DetachCommand extends HostCommand {
  const DetachCommand({required super.ack, required super.entryId});
}

final class StartCommand extends HostCommand {
  const StartCommand({
    required super.ack,
    required super.entryId,
    this.webRtc = false,
  });

  final bool webRtc;
}

final class ResumeCommand extends HostCommand {
  const ResumeCommand({
    required super.ack,
    required super.entryId,
    this.webRtc = false,
  });

  final bool webRtc;
}

Future<bool> _defaultExecutableExists(String path) => File(path).exists();

bool _sameCommand(Map<String, dynamic> first, Map<String, dynamic> second) =>
    first.length == second.length &&
    second.keys.every((key) => first[key] == second[key]);

/// Polls the broker for commands and supervises one game on a dedicated display.
final class Agent {
  Agent({
    required this.client,
    required this.config,
    required this.display,
    required this.watchdog,
    required this.recovery,
    this._startGame = LinuxGame.start,
    this._requestStartMs = watchdog_lib.requestStartMs,
    this._executableExists = _defaultExecutableExists,
    this._idlePollDelay = const Duration(milliseconds: 500),
    this._heartbeatInterval = const Duration(seconds: 2),
  });

  final Client client;
  final AgentConfig config;
  final ManagedDisplay display;
  final watchdog_lib.HostWatchdog watchdog;
  final SaveRecovery? recovery;
  final GameStarter _startGame;
  final int Function() _requestStartMs;
  final Future<bool> Function(String path) _executableExists;
  final Duration _idlePollDelay;
  final Duration _heartbeatInterval;

  SaveSync? _sync;
  bool exiting = false;
  bool _finished = false;
  bool _started = false;
  SpawnedGame? _game;
  Session? _session;
  int? _entry;

  Map<String, dynamic> get _assignment => {
    'state': _session?.state.name ?? 'idle',
    'entryId': _entry,
  };

  Future<Map<String, dynamic>> _poll(
    Map<String, dynamic> response, {
    Map<String, dynamic>? pending,
    Map<String, dynamic>? expectedDrain,
    bool draining = false,
  }) async {
    final started = _requestStartMs();
    final result = await client.hostAgent
        .poll(
          config.id,
          jsonEncode({'secret': config.secret, ..._assignment, ...response}),
        )
        .timeout(const Duration(seconds: 5));
    final command = jsonDecode(result) as Map<String, dynamic>;
    if (pending != null && !_sameCommand(command, pending)) {
      throw StateError('Broker no longer owns this command');
    }
    // Only an ordinary acknowledgement, the initial launch, a verified repeat
    // of in-flight work, or a consistent non-orphan command during drain can
    // renew. Never credit an orphan or a newly queued operation against the
    // preceding command's lease.
    final isOrphan = command['command'] == 'orphan';
    final shouldRenew =
        !isOrphan &&
        (pending != null ||
            (draining
                ? expectedDrain == null || _sameCommand(command, expectedDrain)
                : command.isEmpty ||
                      (_game == null && command['action'] == 'start')));
    if (shouldRenew) {
      await watchdog.acknowledged(started);
    }
    return command;
  }

  Future<Map<String, dynamic>> _execute(HostCommand command) =>
      switch (command) {
        OrphanStopCommand() => _handleStop(command, orphan: true),
        StopCommand() => _handleStop(command, orphan: false),
        StartCommand() => _handleStart(command),
        DetachCommand() => _handleDetach(command),
        ResumeCommand() => _handleResume(command),
      };

  Future<Map<String, dynamic>> _handleStop(
    HostCommand command, {
    required bool orphan,
  }) async {
    if (!orphan && command.entryId != _entry) {
      return {'ack': command.ack, 'failed': true};
    }
    // A restarted broker has no active write grant. Preserve the local save
    // and reconcile it with the next authorized beforeLaunch.
    await _stop(save: !orphan);
    return {'ack': command.ack};
  }

  Future<Map<String, dynamic>> _handleStart(StartCommand command) async {
    final title = config.titles[command.entryId];
    if (_game != null ||
        title == null ||
        !await _executableExists(title.command.first)) {
      return {'ack': command.ack, 'failed': true};
    }
    // Validate the requested transport before touching saves, arming the
    // watchdog or spawning a game process.
    try {
      await display.validateTransport(webRtc: command.webRtc);
    } catch (_) {
      return {'ack': command.ack, 'failed': true};
    }
    if (config.savePaths[command.entryId] case final String directory) {
      final sync = SaveSync.withRequest(
        (game, request) =>
            client.hostAgent.sync(config.id, config.secret, game, request),
        command.entryId,
        directory,
        config: SaveSyncConfig(
          profile: '${client.host}|${config.id}',
          prefix: title.environment['WINEPREFIX'],
          title: title.label,
        ),
      );
      try {
        await (recovery?.beforeLaunch(sync) ?? sync.beforeLaunch());
      } on SaveConflict {
        stderr.writeln(
          'Save conflict preserved. Review the current revision and '
          'the host recovery directory before retrying.',
        );
        return {'ack': command.ack, 'failed': true};
      }
      _sync = sync;
    }
    await watchdog.arm();
    // A prior service failure can leave an old controller on the dedicated
    // display. Clear it only for a configured, broker-authorized game.
    await display.replaceToken(null);
    final game = await _startGame(
      title.command,
      environment: title.environment,
      workingDirectory: title.directory,
      onSpawned: (spawned) {
        _game = spawned;
        return watchdog.supervise(spawned.supervisorPid);
      },
    );
    _started = true;
    final session = Session(display, game);
    _session = session;
    _entry = command.entryId;
    unawaited(
      game.exitCode.then((_) {
        if (identical(_game, game)) _finished = true;
      }),
    );
    try {
      final token = await session.attach(
        prepareDisplay: () => display.selectTransport(webRtc: command.webRtc),
      );
      return {'ack': command.ack, 'token': token};
    } catch (_) {
      // Tear down completely so a failed initial attach never leaves a ghost
      // suspended game occupying the host. Skip afterExit since no player ran.
      await _stop(save: false);
      return {'ack': command.ack, 'failed': true};
    }
  }

  Future<Map<String, dynamic>> _handleDetach(DetachCommand command) async {
    final session = _session;
    if (command.entryId != _entry || session == null) {
      return {'ack': command.ack, 'failed': true};
    }
    await session.detach();
    return {'ack': command.ack};
  }

  Future<Map<String, dynamic>> _handleResume(ResumeCommand command) async {
    final session = _session;
    if (command.entryId != _entry || session == null) {
      return {'ack': command.ack, 'failed': true};
    }
    try {
      final token = await session.attach(
        prepareDisplay: () => display.selectTransport(webRtc: command.webRtc),
      );
      return {'ack': command.ack, 'token': token};
    } catch (_) {
      await session.detach();
      return {'ack': command.ack, 'failed': true};
    }
  }

  Future<void> run() async {
    await watchdog.start();
    var report = <String, dynamic>{};
    while (!exiting) {
      if (_finished || _session?.idleExpired(config.idleLimit) == true) {
        final pending = _assignment;
        Map<String, dynamic>? drainCommand;
        report = await finishWithHeartbeat(
          entry: _entry!,
          finish: _stop,
          poll: () async {
            final response = await _poll(
              pending,
              expectedDrain: drainCommand,
              draining: true,
            );
            if (response.isNotEmpty && response['command'] != 'orphan') {
              drainCommand = response;
            }
            return response;
          },
          interval: _heartbeatInterval,
        );
      } else if (report.isEmpty) {
        // Send the grant to the broker before checking for a new viewer.
        await _session?.poll();
      }
      final rawCommand = await _poll(report);
      if (exiting) break;
      report = {};
      final command = HostCommand.parse(rawCommand);
      if (command != null) {
        // The broker accepts only stable states. Re-send the last accepted
        // one until the operation and its save transfers are complete.
        final pending = _assignment;
        report = await withCommandHeartbeat(() => _execute(command), () async {
          await _poll(pending, pending: rawCommand);
        }, interval: _heartbeatInterval);
      } else {
        await Future<void>.delayed(_idlePollDelay);
      }
    }
  }

  Future<void> _stop({bool save = true}) async {
    final game = _game;
    final sync = _sync;
    final started = _started;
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
      _started = false;
      _game = null;
      _entry = null;
      _session = null;
      _sync = null;
      try {
        if (revoked) await watchdog.release();
      } finally {
        // A failed watchdog cannot veto a confirmed game exit's last save.
        if (save && started && sync != null) {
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
