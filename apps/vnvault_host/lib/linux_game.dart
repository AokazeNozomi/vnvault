import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'session.dart';
import 'src/game_supervisor.dart' as supervisor;
import 'src/linux_proc.dart';

/// The subreaper runs in its own process so unrelated children of the host
/// cannot be mistaken for game helpers. Each AOT entrypoint handles this flag.
const supervisorFlag = '--vnvault-game-supervisor';
Future<void> superviseGame(List<String> args) => supervisor.main(args);

/// Handle exposed to [LinuxGame.start]'s `onSpawned` callback before startup
/// completes, so callers cannot access `id` prematurely.
abstract interface class SpawnedGame {
  int get supervisorPid;
  Future<int> get exitCode;
  Future<void> stop();
}

/// Started game controllable through a [Session] and stoppable via [stop].
abstract interface class ManagedGame implements Game, SpawnedGame {}

final class LinuxGame implements ManagedGame {
  LinuxGame._(this._worker)
    : _responses = StreamIterator(
        _worker.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    unawaited(_worker.stderr.drain<void>());
    unawaited(_worker.stdin.done.catchError((Object _) {}));
  }

  final Process _worker;
  final StreamIterator<String> _responses;
  Future<void>? _stopping;
  late final int id;

  /// The worker exits after the foreground command and its descendants.
  @override
  Future<int> get exitCode => _worker.exitCode;

  /// The managed-display watchdog waits for this subreaper during cleanup.
  @override
  int get supervisorPid => _worker.pid;

  /// [onSpawned] lets the managed agent retain cleanup ownership before the
  /// worker's first reply without exposing `id`, `suspend` or `resume` early.
  static Future<LinuxGame> start(
    List<String> command, {
    Map<String, String> environment = const {},
    String? workingDirectory,
    Future<void> Function(SpawnedGame game)? onSpawned,
  }) async {
    if (!Platform.isLinux ||
        command.isEmpty ||
        !command.first.startsWith('/')) {
      throw ArgumentError('Supply an absolute Linux executable path');
    }
    final entry = await resolveHelperEntry(
      supervisorFlag,
      'package:vnvault_host/src/game_supervisor.dart',
    );
    final worker = await Process.start(
      Platform.resolvedExecutable,
      [entry, ...command],
      includeParentEnvironment: false,
      workingDirectory: workingDirectory,
      environment: {
        for (final key in [
          'PATH',
          'HOME',
          'USER',
          'LANG',
          'DISPLAY',
          'XAUTHORITY',
          'XDG_RUNTIME_DIR',
          'PULSE_SERVER',
          'WAYLAND_DISPLAY',
        ])
          if (Platform.environment[key] case final String value) key: value,
        ...environment,
      },
    );
    final game = LinuxGame._(worker);
    try {
      await onSpawned?.call(game);
      game.id = int.parse(await game._read());
      return game;
    } catch (_) {
      await game.stop();
      rethrow;
    }
  }

  Future<String> _read() async {
    if (!await _responses.moveNext().timeout(const Duration(seconds: 5))) {
      throw StateError('Game supervisor exited');
    }
    return _responses.current;
  }

  Future<void> _command(String action) async {
    _worker.stdin.writeln(action);
    if (await _read() != action) {
      throw StateError('Unexpected game supervisor response');
    }
  }

  @override
  Future<void> suspend() => _command('pause');

  @override
  Future<void> resume() => _command('resume');

  @override
  Future<void> stop() => _stopping ??= _stop();

  Future<void> _stop() async {
    try {
      await _worker.stdin.close();
    } on IOException {
      // The worker may already have cleaned up after a natural exit.
    }
    try {
      if (await exitCode.timeout(const Duration(seconds: 9)) != 0) {
        throw StateError('Game supervisor could not confirm cleanup');
      }
    } finally {
      await _responses.cancel();
    }
  }
}
