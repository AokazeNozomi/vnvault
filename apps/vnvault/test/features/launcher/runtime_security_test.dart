import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/launcher/windows_job.dart';
import 'package:vnvault/features/vault/vault_controller.dart';

import '../../support/fakes.dart';

// Exercise a bootstrapper which exits, leaving an orphaned game in its own
// session with no current directory or open files inside the mount.
class _HelperProfile extends LaunchProfile {
  const _HelperProfile({this.missing = false}) : super(japanese: false);
  final bool missing;

  @override
  List<String> command(String executable, {String? bin}) => [
    missing ? '/missing/vnvault-fixture' : '/usr/bin/python3',
    '-c',
    r'''
import os, signal, time
from pathlib import Path
install = Path.cwd()
root = install.parent
assert Path(os.environ["HOME"]) == root / "home"
assert Path(os.environ["TMPDIR"]) == root / "temp"
for name in ("cache", "config", "data", "state"):
    assert Path(os.environ["XDG_" + name.upper() + "_HOME"]) == root / name
if os.fork():
    os._exit(0)
os.setsid()
os.chdir("/")
def stop(*args):
    (install / "stopped").touch()
    os._exit(0)
signal.signal(signal.SIGTERM, stop)
(install / "ready").touch()
time.sleep(20)
''',
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = Uri.parse('https://library.invalid/');
  const token = 'fixture-token';
  const password = 'long fixture passphrase';
  late Directory temp;
  late GameRuntime runtime;
  late DiskVaultStorage disk;
  late VaultController vault;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vnvault-runtime-');
    disk = DiskVaultStorage(temp);
    runtime = GameRuntime(
      private: true,
      linuxSupervisor: p.join(temp.path, 'vnvault-supervisor'),
    );
    vault = VaultController(
      runtime: runtime,
      storage: disk,
      onBeforeUnmount: () async {
        expect(vault.session, isNull);
        expect(runtime.locked, isTrue);
        disk.events.add('close');
      },
    );
  });

  tearDown(() async {
    await vault.lock();
    vault.dispose();
    for (var attempt = 0; ; attempt++) {
      try {
        await temp.delete(recursive: true);
        break;
      } on FileSystemException catch (error) {
        // On Windows, handles held briefly by the system scanner can outlive
        // a terminated process. Never suppress a persistent sharing violation.
        if (!Platform.isWindows ||
            error.osError?.errorCode != 32 ||
            attempt >= 20) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  test(
    'private launches cannot escape their roots or start after lock',
    () async {
      Future<GameProcess> launch(String exe) => runtime.launch(
        directory: temp,
        executable: exe,
        prefix: Directory(p.join(temp.path, 'prefix')),
      );
      if (!GameRuntime.supported) {
        await expectLater(launch('game.exe'), throwsA(isA<UnsupportedError>()));
        await vault.initialize(password, server: server, token: token);
        await expectLater(launch('game.exe'), throwsA(isA<UnsupportedError>()));
        expect(runtime.running, isFalse);
        return;
      }
      await expectLater(launch('game.exe'), throwsStateError);
      await vault.initialize(password, server: server, token: token);
      for (final exe in [
        '../other.exe',
        r'..\outside.exe',
        '/other.exe',
        'test.bat',
        'bad:game.exe',
      ]) {
        await expectLater(launch(exe), throwsFormatException);
      }
      await File(p.join(temp.path, 'game.exe')).create();
      await expectLater(
        launch('game.exe'),
        throwsA(isA<FileSystemException>()),
      );
      await vault.lock();
      await expectLater(launch('game.exe'), throwsStateError);
    },
  );

  test(
    'Windows argument quoting protects embedded quotes and trailing slashes',
    () {
      expect(windowsArgument(''), '""');
      expect(windowsArgument('game "name"'), r'"game \"name\""');
      expect(windowsArgument('c:\\path\\'), r'"c:\path\\"');
    },
  );

  test('Windows Job Object tracks and terminates a loopback fixture', () async {
    final executable = p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'PING.EXE',
    );
    final game = WindowsJob.start(executable, temp.path, [
      '-n',
      '30',
      '127.0.0.1',
    ]);
    addTearDown(game.stop);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await game.stop();
    expect(await game.exitCode, 1);
    await game.stop();
  }, skip: !Platform.isWindows);

  test(
    'prefix must be relative to the verified mount even when it does not exist',
    () async {
      final folder = await Directory(p.join(temp.path, 'root')).create();
      final install = await Directory(p.join(folder.path, 'game')).create();
      await File(p.join(install.path, 'game.exe')).create();
      runtime.enablePrivate(folder);
      final outside = Directory(p.join(temp.path, 'unrelated', 'prefix'));
      await expectLater(
        runtime.launch(
          directory: install,
          executable: 'game.exe',
          prefix: outside,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await outside.exists(), isFalse);
      await runtime.stopAll();
    },
    skip: !(Platform.isWindows || Platform.isLinux),
  );

  test(
    'private Windows child sees only redirected profile and temp paths',
    () async {
      final executable = p.join(
        Platform.environment['SystemRoot']!,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final profile = await Directory(p.join(temp.path, 'private profile'))
          .create();
      final scratch = await Directory(p.join(profile.path, 'Temp')).create();
      final game = WindowsJob.start(executable, temp.path, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r"""[System.IO.File]::WriteAllLines('paths.txt', [string[]]@(
        $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, $env:TEMP, $env:TMP,
        ($env:HOMEDRIVE + $env:HOMEPATH)))""",
      ], privateHome: profile.path);
      addTearDown(game.stop);
      expect(await game.exitCode.timeout(const Duration(seconds: 20)), 0);
      expect(await File(p.join(temp.path, 'paths.txt')).readAsLines(), [
        profile.path,
        p.join(profile.path, 'AppData', 'Roaming'),
        p.join(profile.path, 'AppData', 'Local'),
        scratch.path,
        scratch.path,
        profile.path,
      ]);
    },
    skip: !Platform.isWindows,
  );

  test('locking closes a live private Windows job before unmount', () async {
    final install = await Directory(p.join(temp.path, 'game')).create();
    final prefix = Directory(p.join(temp.path, 'prefix'));
    final source = p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'PING.EXE',
    );
    await File(source).copy(p.join(install.path, 'game.exe'));
    await vault.initialize(password, server: server, token: token);
    final process = await runtime.launch(
      directory: install,
      prefix: prefix,
      executable: 'game.exe',
      profile: const LaunchProfile(arguments: ['-n', '30', '127.0.0.1']),
    );
    expect(runtime.running, isTrue);
    expect(
      await Directory(p.join(prefix.path, 'profile', 'Temp')).exists(),
      isTrue,
    );
    await vault.lock();
    expect(await process.exitCode, 1);
    expect(runtime.running, isFalse);
    expect(disk.events, ['mount', 'close', 'unmount']);
  }, skip: !Platform.isWindows);

  test(
    'Linux lock stops an orphaned game in a new session',
    () async {
      final dart = Platform.environment['FLUTTER_ROOT'];
      final build = await Process.run(
        dart != null
            ? p.join(dart, 'bin', 'cache', 'dart-sdk', 'bin', 'dart')
            : 'dart',
        [
          'compile',
          'exe',
          p.absolute('../vnvault_host/bin/local_game.dart'),
          '-o',
          p.join(temp.path, 'vnvault-supervisor'),
        ],
      );
      expect(build.exitCode, 0, reason: build.stderr.toString());
      for (final account in ['first', 'second']) {
        final owner = await Directory(p.join(temp.path, account)).create();
        final install = await Directory(p.join(owner.path, 'game')).create();
        await File(p.join(install.path, 'game.exe')).create();
        await vault.initialize(password, server: server, token: token);
        runtime.usePrivateProfile(owner);
        final rejected = await runtime.launch(
          directory: install,
          executable: 'game.exe',
          prefix: Directory(p.join(owner.path, 'prefix')),
          profile: const _HelperProfile(missing: true),
        );
        await expectLater(rejected.exitCode, throwsStateError);
        expect(runtime.running, isFalse);
        await runtime.launch(
          directory: install,
          executable: 'game.exe',
          prefix: Directory(p.join(owner.path, 'prefix')),
          profile: const _HelperProfile(),
        );
        final ready = File(p.join(install.path, 'ready'));
        for (var i = 0; i < 100 && !await ready.exists(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(await ready.exists(), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(runtime.running, isTrue);
        await vault.lock();
        expect(await File(p.join(install.path, 'stopped')).exists(), isTrue);
        expect(runtime.running, isFalse);
        expect(disk.events, ['mount', 'close', 'unmount']);
        expect(await Directory(p.join(temp.path, 'home')).exists(), isFalse);
        disk.events.clear();
      }
    },
    skip: !Platform.isLinux,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a lost supervisor cannot signal successful cleanup', () async {
    final install = await Directory(p.join(temp.path, 'game')).create();
    await File(p.join(install.path, 'game.exe')).create();
    // Exits with status 1 but without a launch rejection acknowledgment.
    final broken = GameRuntime(private: true, linuxSupervisor: '/bin/false')
      ..enablePrivate(temp);
    final game = await broken.launch(
      directory: install,
      executable: 'game.exe',
      prefix: Directory(p.join(temp.path, 'prefix')),
    );
    await expectLater(game.exitCode, throwsStateError);
    expect(broken.running, isTrue);
    await expectLater(broken.stopAll(), throwsStateError);
    expect(broken.locked, isTrue);
    expect(() => broken.enablePrivate(temp), throwsStateError);
  }, skip: !Platform.isLinux);

  test('private profile paths must not follow a link', () async {
    final install = await Directory(p.join(temp.path, 'game')).create();
    await File(p.join(install.path, 'game.exe')).create();
    final target = await Directory.systemTemp.createTemp('vnvault-other-');
    addTearDown(() => target.delete(recursive: true));
    final prefix = await Directory(p.join(temp.path, 'prefix')).create();
    final link = Platform.isWindows
        ? p.join(prefix.path, 'profile')
        : p.join(temp.path, 'home');
    await Link(link).create(target.path);
    await vault.initialize(password, server: server, token: token);
    await expectLater(
      runtime.launch(
        directory: install,
        executable: 'game.exe',
        prefix: prefix,
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await target.list().isEmpty, isTrue);
  }, skip: !GameRuntime.supported);

  test('Steam discovery reads installed manifests only in Standard', () async {
    final main = await Directory(p.join(temp.path, 'steamapps')).create();
    final other = await Directory(p.join(temp.path, 'more games', 'steamapps'))
        .create(recursive: true);
    final folders = File(p.join(main.path, 'libraryfolders.vdf'));
    final escaped = other.parent.path.replaceAll('\\', r'\\');
    final source = '"libraryfolders"\n{\n"1"\n{\n"path" "$escaped"\n}\n}';
    await folders.writeAsString(source);
    Future<void> add(
      Directory directory,
      int id,
      String name, {
      int flags = 4,
      int? claimed,
    }) async {
      await File(p.join(directory.path, 'appmanifest_$id.acf')).writeAsString(
        '"AppState"\n{\n"appid" "${claimed ?? id}"\n"name" "$name"\n"StateFlags" "$flags"\n}',
      );
    }

    await add(main, 12, 'Example');
    await add(other, 13, 'Another');
    await add(other, 14, 'Removed', flags: 1);
    await add(other, 15, 'Mismatched', claimed: 16);
    await add(other, 12, 'Duplicate');
    final games = await GameRuntime().discoverSteam(roots: [temp]);
    expect(games.map((game) => game.appId), [13, 12]);
    expect(games.first.name, 'Another');
    expect(await folders.readAsString(), source);
    await vault.initialize(password, server: server, token: token);
    expect(await runtime.discoverSteam(roots: [temp]), isEmpty);
    await expectLater(runtime.launchSteam(games.first), throwsStateError);
  }, skip: !GameRuntime.supported);
}
