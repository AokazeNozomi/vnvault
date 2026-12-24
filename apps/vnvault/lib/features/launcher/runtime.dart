import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../vault/windows_job.dart';

part 'steam.dart';

class LaunchProfile {
  const LaunchProfile({
    this.wine = false,
    this.protonPath,
    this.japanese = true,
    this.dxvk = true,
    this.gamescope = false,
    this.arguments = const [],
  });

  final bool wine;
  final String? protonPath;
  final bool japanese;
  final bool dxvk;
  final bool gamescope;
  final List<String> arguments;
}

class GameProcess {
  GameProcess._(this.exitCode, this._stop);
  final Future<int> exitCode;
  final Future<void> Function() _stop;
  Future<void> stop() => _stop();
}

class GameRuntime {
  GameRuntime({this.private = false});

  static bool get supported => Platform.isWindows || Platform.isLinux;
  final bool private;
  final _games = <GameProcess>{};
  final _pending = <Future<GameProcess>>{};
  Directory? _allowedRoot;
  int _generation = 0;
  bool _stopping = false;

  bool get running => _games.isNotEmpty || _pending.isNotEmpty;
  bool get locked => _stopping || (private && _allowedRoot == null);

  Future<List<SteamGame>> discoverSteam({Iterable<Directory>? roots}) async {
    if (private || !supported || locked) return const [];
    return _discoverSteam(roots ?? await _steamRoots());
  }

  Future<void> launchSteam(SteamGame game) async {
    if (private || !supported || locked) {
      throw StateError('Steam unavailable');
    }
    final executable = Platform.isWindows
        ? p.join((await _steamRoots()).first.path, 'steam.exe')
        : 'steam';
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
          onError: (Object _, StackTrace _) {
            _games.remove(game);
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
    if (mount != null) {
      final root = await mount.resolveSymbolicLinks();
      if (!p.isWithin(root, install) ||
          !p.isWithin(root, p.normalize(prefix.absolute.path))) {
        throw const FileSystemException('Invalid private launch paths');
      }
    }
    if (generation != _generation) throw StateError('Runtime locked');
    if (Platform.isWindows) {
      final job = WindowsJob.start(path, install, profile.arguments);
      return GameProcess._(job.exitCode, job.stop);
    }

    final runtime = profile.wine ? 'wine' : 'umu-run';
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
      'WINEPREFIX': prefix.absolute.path,
      if (profile.japanese) ...{'LANG': 'ja_JP.UTF-8', 'LC_ALL': 'ja_JP.UTF-8'},
      if (!profile.dxvk) 'PROTON_USE_WINED3D': '1',
      if (!profile.wine) ...{
        'GAMEID': 'umu-default',
        'PROTONPATH': profile.protonPath ?? 'GE-Proton',
      },
      if (mount != null) ...{
        'XDG_CACHE_HOME': p.join(mount.path, 'cache'),
        'XDG_CONFIG_HOME': p.join(mount.path, 'config'),
        'XDG_DATA_HOME': p.join(mount.path, 'data'),
        'XDG_STATE_HOME': p.join(mount.path, 'state'),
        'WINEDEBUG': '-all',
      },
    };
    if (mount != null) {
      // Create one component at a time. Never follow an existing symlink
      // out of the mount when preparing the Wine prefix.
      var at = mount.path;
      for (final part in p.split(
        p.relative(prefix.absolute.path, from: mount.path),
      )) {
        at = p.join(at, part);
        final type = await FileSystemEntity.type(at, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          if (generation != _generation) throw StateError('Runtime locked');
          await Directory(at).create();
        } else if (type != FileSystemEntityType.directory) {
          throw const FileSystemException('Invalid private prefix');
        }
      }
    } else {
      await prefix.create(recursive: true);
    }
    if (generation != _generation) throw StateError('Runtime locked');
    final process = await Process.start(
      '/usr/bin/setsid',
      [
        if (profile.gamescope) ...['gamescope', '--'],
        runtime,
        path,
        ...profile.arguments,
      ],
      workingDirectory: install,
      includeParentEnvironment: false,
      environment: env,
    );
    unawaited(process.stdin.close());
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    final group = _LinuxGroup(process);
    return GameProcess._(group.exitCode, group.stop);
  }

  Future<void> stopAll() async {
    _generation++;
    _allowedRoot = null;
    _stopping = true;
    try {
      for (final pending in _pending.toList()) {
        try {
          await pending;
        } on Object {
          /* A cancelled launch never started. */
        }
      }
      await Future.wait(_games.toList().map((game) => game.stop()));
    } finally {
      _stopping = false;
    }
  }
}

/// A process group survives ordinary launcher-to-game handoffs. Processes
/// starting their own sessions require additional containment by the host.
final class _LinuxGroup {
  _LinuxGroup(this.process);
  final Process process;
  late final Future<int> exitCode = _wait();
  bool _finished = false;

  Future<bool> _alive() async {
    final group = process.pid.toString();
    await for (final item in Directory('/proc').list(followLinks: false)) {
      if (item is! Directory || int.tryParse(p.basename(item.path)) == null) {
        continue;
      }
      try {
        final stat = await File(p.join(item.path, 'stat')).readAsString();
        final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
        if (fields[2] == group && fields[3] == group && fields.first != 'Z') {
          return true;
        }
      } on FileSystemException {
        // Process exited while enumerating the group.
      }
    }
    return false;
  }

  Future<int> _wait() async {
    final status = await process.exitCode;
    while (await _alive()) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    _finished = true;
    return status;
  }

  Future<void> stop() async {
    if (_finished) return;
    if (process.pid <= 1) throw StateError('Invalid process group');
    void signal(ProcessSignal signal) {
      if (!Process.killPid(-process.pid, signal)) process.kill(signal);
    }

    signal(ProcessSignal.sigterm);
    try {
      await exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      if (!_finished) signal(ProcessSignal.sigkill);
      await exitCode.timeout(const Duration(seconds: 3));
    }
  }
}
