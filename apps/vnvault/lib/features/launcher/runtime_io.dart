import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/linux_profile.dart';

import '../../core/platform.dart';
import 'steam_io.dart';
import 'windows_job.dart';

export 'steam_io.dart' show SteamGame;

part 'runtime_io.g.dart';

@Riverpod(keepAlive: true)
GameRuntime gameRuntime(Ref ref) => throw StateError('No server selected');

typedef LaunchProfile = LinuxProfile;

class GameProcess {
  GameProcess._(this.exitCode, this._stop);
  final Future<int> exitCode;
  final Future<void> Function() _stop;
  Future<void> stop() => _stop();
}

class GameRuntime {
  GameRuntime({this.private = false, this._linuxSupervisor});

  static bool get supported => isDesktop;
  final bool private;
  final String? _linuxSupervisor;
  final _games = <GameProcess>{};
  final _pending = <Future<GameProcess>>{};
  Directory? _allowedRoot;
  int _generation = 0;
  Future<void>? _shutdown;
  bool get _stopping => _shutdown != null;

  bool get running => _games.isNotEmpty || _pending.isNotEmpty;
  bool get locked => _stopping || (private && _allowedRoot == null);

  Future<List<SteamGame>> discoverSteam({Iterable<Directory>? roots}) async {
    if (private || !supported || locked) return const [];
    return discoverSteamGames(roots ?? await steamRoots());
  }

  Future<void> launchSteam(SteamGame game) async {
    if (private || !supported || locked) {
      throw StateError('Steam unavailable');
    }
    final String executable;
    if (Platform.isWindows) {
      String? found;
      for (final root in await steamRoots()) {
        final candidate = p.join(root.path, 'steam.exe');
        if (await FileSystemEntity.type(candidate, followLinks: false) ==
            FileSystemEntityType.file) {
          found = candidate;
          break;
        }
      }
      if (found == null) throw StateError('Steam unavailable');
      executable = found;
    } else {
      executable = 'steam';
    }
    await Process.start(executable, [
      '-applaunch',
      game.appId.toString(),
    ], mode: ProcessStartMode.detached);
  }

  /// Called only by the vault controller after a verified mount.
  void enablePrivate(Directory mount) {
    if (!private || _stopping || running) throw StateError('Runtime busy');
    _allowedRoot = mount;
  }

  /// Narrow launch paths, including the Linux home and XDG folders, to the
  /// selected owner. Switching accounts requires releasing the old session.
  Future<void> usePrivateProfile(Directory profile) async {
    final mount = _allowedRoot;
    if (mount == null ||
        !p.equals(profile.parent.absolute.path, mount.absolute.path) ||
        !p.isWithin(mount.absolute.path, profile.absolute.path) ||
        await FileSystemEntity.type(profile.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw StateError('Invalid private profile');
    }
    enablePrivate(profile);
  }

  Future<GameProcess> launch({
    required Directory directory,
    required String executable,
    required Directory prefix,
    LaunchProfile profile = const LaunchProfile(),
  }) async {
    if (!supported) {
      throw UnsupportedError('Local play requires Windows or Linux');
    }
    if (_stopping || (private && _allowedRoot == null)) {
      throw StateError('Runtime locked');
    }
    final pending = _start(directory, executable, prefix, profile, _generation);
    _pending.add(pending);
    try {
      final game = await pending;
      _games.add(game);
      unawaited(
        game.exitCode.then<void>(
          (_) {
            _games.remove(game);
          },
          onError: (Object error, StackTrace _) {
            // A crashed supervisor can leave a live descendant. Do not
            // release private storage without proof of complete shutdown.
            if (!private || error is _LaunchRejected) _games.remove(game);
          },
        ),
      );
      return game;
    } finally {
      _pending.remove(pending);
    }
  }

  Future<GameProcess> _start(
    Directory directory,
    String executable,
    Directory prefix,
    LaunchProfile profile,
    int generation,
  ) async {
    if (executable.isEmpty ||
        !executable.toLowerCase().endsWith('.exe') ||
        p.isAbsolute(executable) ||
        p.windows.isAbsolute(executable) ||
        executable
            .split(RegExp(r'[/\\]'))
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        executable.contains(RegExp(r'[\x00-\x1f:]')) ||
        profile.arguments.any((s) => s.contains('\x00'))) {
      throw const FormatException('Invalid launch profile');
    }
    final mount = _allowedRoot;
    final install = await directory.resolveSymbolicLinks();
    final candidate = File(p.join(install, executable));
    if (await FileSystemEntity.type(candidate.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Missing executable');
    }
    final path = await candidate.resolveSymbolicLinks();
    if (!p.isWithin(install, path)) {
      throw const FileSystemException('Invalid executable');
    }
    String? privateHome;
    if (mount != null) {
      final root = await mount.resolveSymbolicLinks();
      // An uncreated prefix still uses the mount's spelling. Windows can
      // expand an 8.3 parent name when resolving an existing installation.
      // Compare like paths, then check the actual directory after creation.
      final requestedRoot = p.normalize(mount.absolute.path);
      if (!p.isWithin(root, install) ||
          !p.isWithin(requestedRoot, prefix.absolute.path) ||
          prefix.absolute.path != p.normalize(prefix.absolute.path)) {
        throw const FileSystemException('Invalid private launch paths');
      }
      privateHome = Platform.isWindows
          ? p.join(prefix.path, 'profile')
          : p.join(mount.path, 'home');
      for (final directory in [
        prefix.path,
        privateHome,
        if (Platform.isWindows) ...[
          p.join(privateHome, 'AppData', 'Local'),
          p.join(privateHome, 'AppData', 'Roaming'),
          p.join(privateHome, 'Documents'),
          p.join(privateHome, 'Temp'),
        ] else
          for (final name in ['cache', 'config', 'data', 'state', 'temp'])
            p.join(mount.path, name),
      ]) {
        await _preparePrivate(mount.path, directory, generation);
        final expected = p.join(root, p.relative(directory, from: mount.path));
        final resolved = await Directory(directory).resolveSymbolicLinks();
        if (!p.isWithin(root, resolved) || !p.equals(resolved, expected)) {
          throw const FileSystemException('Invalid private directory');
        }
      }
    }
    if (generation != _generation) throw StateError('Runtime locked');
    if (Platform.isWindows) {
      final job = WindowsJob.start(
        path,
        install,
        profile.arguments,
        privateHome: privateHome,
      );
      return GameProcess._(job.exitCode, job.stop);
    }

    final home = Platform.environment['HOME'];
    final env = <String, String>{
      for (final key in [
        'USER',
        'LOGNAME',
        'HOME',
        'DISPLAY',
        'WAYLAND_DISPLAY',
        'XAUTHORITY',
        'XDG_RUNTIME_DIR',
        'PULSE_SERVER',
        'DBUS_SESSION_BUS_ADDRESS',
        'LANG',
        'PATH',
        'XDG_CURRENT_DESKTOP',
        'SDL_GAMECONTROLLERCONFIG',
        'LD_LIBRARY_PATH',
      ])
        if (Platform.environment[key] case final String value) key: value,
      ...profile.environment(prefix.absolute.path),
      if (mount != null) ...{
        'HOME': privateHome!,
        'TMPDIR': p.join(mount.path, 'temp'),
        if (Platform.environment['XAUTHORITY'] == null && home != null)
          'XAUTHORITY': p.join(home, '.Xauthority'),
        'XDG_CACHE_HOME': p.join(mount.path, 'cache'),
        'XDG_CONFIG_HOME': p.join(mount.path, 'config'),
        'XDG_DATA_HOME': p.join(mount.path, 'data'),
        'XDG_STATE_HOME': p.join(mount.path, 'state'),
        'WINEDEBUG': '-all',
      },
    };
    if (mount == null) {
      await prefix.create(recursive: true);
    }
    final supervisor =
        _linuxSupervisor ??
        p.join(p.dirname(Platform.resolvedExecutable), 'vnvault-supervisor');
    if (!p.isAbsolute(supervisor) ||
        await FileSystemEntity.type(supervisor, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FileSystemException('Missing Linux game supervisor');
    }
    if (generation != _generation) throw StateError('Runtime locked');
    final process = await Process.start(
      supervisor,
      profile.command(path),
      workingDirectory: install,
      includeParentEnvironment: false,
      environment: env,
    );
    unawaited(process.stderr.drain<void>());
    final game = _LinuxGame(process);
    return GameProcess._(game.exitCode, game.stop);
  }

  Future<void> _preparePrivate(
    String root,
    String directory,
    int generation,
  ) async {
    // Never follow a game-created symlink from a cache, profile or prefix
    // into an ordinary user directory.
    if (!p.isWithin(root, directory)) {
      throw const FileSystemException('Invalid private directory');
    }
    var at = root;
    for (final part in p.split(p.relative(directory, from: root))) {
      at = p.join(at, part);
      final type = await FileSystemEntity.type(at, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        if (generation != _generation) throw StateError('Runtime locked');
        await Directory(at).create();
      } else if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid private directory');
      }
    }
  }

  Future<void> stopAll() =>
      _shutdown ??= _stopAll().whenComplete(() => _shutdown = null);

  Future<void> _stopAll() async {
    _generation++;
    _allowedRoot = null;
    for (final pending in _pending.toList()) {
      try {
        await pending;
      } on Object {
        /* A cancelled launch never started. */
      }
    }
    await Future.wait(_games.toList().map((game) => game.stop()));
  }
}

/// The packaged supervisor adopts orphaned descendants, including games
/// started in a separate session. Only its dedicated pipe reports status.
/// Closing stdin also requests termination when the launcher itself dies.
final class _LinuxGame {
  _LinuxGame(this.process);
  final Process process;
  late final Future<int> exitCode = _wait();
  late final Future<void> _closeInput = _close();

  Future<void> _close() async {
    try {
      await process.stdin.close();
    } on IOException {
      // The supervisor can exit naturally before its input is closed.
    }
  }

  Future<int> _wait() async {
    try {
      final events = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .toList();
      final code = await process.exitCode;
      if (events case ['ready', 'stopped'] when code == 0) return 0;
      if (events case ['failed'] when code == 1) throw _LaunchRejected();
      throw StateError('Game shutdown was not confirmed');
    } finally {
      await _closeInput;
    }
  }

  Future<void> stop() async {
    await _closeInput;
    try {
      await exitCode.timeout(const Duration(seconds: 8));
    } on _LaunchRejected {
      // Process.start failed before a game was created.
    }
  }
}

final class _LaunchRejected extends StateError {
  _LaunchRejected() : super('Could not start the game');
}
