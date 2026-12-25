import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/core/gamepad.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/sleep_watch.dart';
import 'package:vnvault/features/vault/storage.dart';
import 'package:vnvault/features/vault/vault.dart';
import 'package:vnvault/features/vault/windows_job.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';

import 'native_pad.dart';

Future<void> _shortcut(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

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

class _Disk implements VaultStorageMonitor {
  _Disk(this.directory);
  final Directory directory;
  final events = <String>[];
  bool refuse = false;
  bool busy = false;
  Completer<void>? gate;
  Future<bool>? probe;

  @override
  Future<bool> attached() => probe ?? Future.value(true);

  @override
  Future<bool> configured() async =>
      File(p.join(directory.path, 'connection.json')).exists();

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    events.add('mount');
    await gate?.future;
    return directory;
  }

  @override
  Future<void> unmount() async {
    events.add('unmount');
    if (refuse) throw StateError('Simulated busy mount');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = Uri.parse('https://library.invalid/');
  const token = 'fixture-token';
  const password = 'long fixture passphrase';
  late Directory temp;
  late GameRuntime runtime;
  late _Disk disk;
  late VaultController vault;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vnvault-');
    disk = _Disk(temp);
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
        if (disk.busy) throw StateError('Pending writes');
      },
    );
  });
  tearDown(() async {
    disk.refuse = false;
    disk.busy = false;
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

  group('sleep protection before mount', () {
    late StreamController<bool> preparing;
    late Completer<String?> confirmOwner;

    setUp(() {
      preparing = StreamController<bool>.broadcast();
      final owners = StreamController<DBusNameOwnerChangedEvent>.broadcast();
      confirmOwner = Completer<String?>();
      var queries = 0;
      vault.dispose();
      vault = VaultController(
        runtime: runtime,
        storage: disk,
        watchSleep: (lock) => SleepWatch(
          preparing: preparing.stream,
          owners: owners.stream,
          readOwner: () async {
            if (++queries == 1) return ':1.3';
            return confirmOwner.future;
          },
          disconnect: () async {
            await owners.close();
            await preparing.close();
          },
          lock: lock,
        ),
      );
    });

    for (final offline in [false, true]) {
      final mode = offline ? 'offline' : 'online';
      test('$mode startup never mounts with an unconfirmed manager', () async {
        await File(p.join(temp.path, 'connection.json'))
            .writeAsString('{"server":"https://library.invalid/"}');
        final attempt = offline
            ? vault.unlockOffline(password)
            : vault.unlock(password, token: token);
        if (offline && !GameRuntime.supported) {
          await expectLater(attempt, throwsFormatException);
          expect(preparing.hasListener, isFalse);
          expect(disk.events, isEmpty);
          return;
        }
        final denied = expectLater(attempt, throwsStateError);
        await Future<void>.delayed(Duration.zero);
        expect(preparing.hasListener, isTrue);
        expect(vault.session, isNull);
        expect(runtime.locked, isTrue);
        expect(disk.events, isNot(contains('mount')));
        confirmOwner.complete(null);
        await denied;
        await vault.lock();
        expect(disk.events, isNot(contains('mount')));
        expect(vault.session, isNull);
      });
    }

    test('manual lock cancels startup even without a reply', () async {
      final attempt = vault.initialize(password, server: server, token: token);
      final denied = expectLater(attempt, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      await vault.lock();
      await denied;
      confirmOwner.complete(':1.3');
      expect(preparing.hasListener, isFalse);
      expect(disk.events, isNot(contains('mount')));
      expect(vault.session, isNull);
    });

    test('a verified session clears the token and unmounts on sleep', () async {
      final opening = vault.initialize(password, server: server, token: token);
      await Future<void>.delayed(Duration.zero);
      expect(disk.events, isEmpty);
      confirmOwner.complete(':1.3');
      final session = await opening;
      expect(session.token, token);
      preparing.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(vault.session, session);
      preparing.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(vault.session, isNull);
      expect(session.token, isEmpty);
      await vault.lock();
      expect(disk.events, ['mount', 'unmount']);
      expect(preparing.hasListener, isFalse);
    });
  });

  test('disconnects before unmount and never writes the API token', () async {
    final first = await vault.initialize(
      password,
      server: server,
      token: token,
    );
    expect(await File(p.join(temp.path, 'connection.json')).exists(), isFalse);
    await vault.saveServer(first);
    expect(runtime.locked, isFalse);
    expect(await vault.configured(), isTrue);
    final config = await File(p.join(temp.path, 'connection.json'))
        .readAsString();
    expect(config, isNot(contains(token)));
    expect(config, isNot(contains(password)));
    final lock = vault.lock();
    expect(vault.session, isNull);
    expect(first.token, isEmpty);
    expect(identical(lock, vault.lock()), isTrue);
    await lock;
    expect(disk.events, ['mount', 'close', 'unmount']);
    expect(runtime.locked, isTrue);
    final second = await vault.unlock(password, token: 'next');
    expect(second.server, server);
    expect(second.token, 'next');
  });

  test(
    'a failed unmount prevents reopening until cleanup is verified',
    () async {
      final session = await vault.initialize(
        password,
        server: server,
        token: token,
      );
      disk.refuse = true;
      await expectLater(vault.lock(), throwsStateError);
      await expectLater(vault.requireCleanupStorage(session), throwsStateError);
      expect(vault.cleanupRequired, isTrue);
      expect(vault.session, isNull);
      await expectLater(vault.unlock(password, token: token), throwsStateError);
      disk.refuse = false;
      await vault.lock();
      expect(disk.events, ['mount', 'close', 'unmount', 'unmount']);
      expect(vault.cleanupRequired, isFalse);
    },
  );

  test('a panic during authentication invalidates a late mount', () async {
    disk.gate = Completer<void>();
    final opening = vault.initialize(password, server: server, token: token);
    final cancelled = expectLater(opening, throwsStateError);
    final locked = vault.lock();
    disk.gate!.complete();
    await cancelled;
    await locked;
    expect(vault.session, isNull);
    expect(runtime.locked, isTrue);
    expect(disk.events, contains('unmount'));
  });

  test('lost storage closes only the session being checked', () async {
    final initial = await vault.initialize(
      password,
      server: server,
      token: token,
    );
    await vault.saveServer(initial);
    await vault.requireStorage(initial);
    final probe = Completer<bool>();
    disk.probe = probe.future;
    final firstCheck = vault.checkStorage();
    await vault.lock();
    final current = await vault.unlock(password, token: 'next');
    probe.complete(false);
    await firstCheck;
    await expectLater(vault.requireStorage(initial), throwsStateError);
    await expectLater(vault.requireStorage(current), throwsStateError);
    expect(vault.session, same(current));
    await vault.checkStorage();
    expect(vault.session, isNull);
    expect(runtime.locked, isTrue);
    expect(current.token, isEmpty);
    expect(vault.cleanupRequired, isFalse);
    await vault.unlock(password, token: 'last');
    disk.probe = Future.error(const FileSystemException('Drive missing'));
    await vault.checkStorage();
    expect(vault.session, isNull);
  });

  test('lock immediately rejects work and drains an active transfer', () async {
    late final LibraryConnection connection;
    final active = VaultController(
      runtime: runtime,
      storage: disk,
      onBeforeUnmount: () => connection.close(),
    );
    addTearDown(active.dispose);
    final session = await active.initialize(
      password,
      server: server,
      token: token,
    );
    connection = await LibraryConnection.open(
      origin: server,
      key: '',
      root: temp,
      runtime: runtime,
      private: true,
      inMemory: true,
      verifyStorage: () => active.requireStorage(session),
      verifyCleanup: () => active.requireCleanupStorage(session),
    );
    final writing = Completer<void>();
    final operation = connection.exclusive(7, () async {
      await writing.future;
      await expectLater(connection.verifyStorage!(), throwsStateError);
      await connection.verifyCleanup!();
      disk.events.add('flushed');
    });
    final locking = active.lock();
    expect(session.token, isEmpty);
    expect(connection.closed, isTrue);
    expect(runtime.locked, isTrue);
    await expectLater(connection.track(() async {}), throwsStateError);
    expect(active.closing, isTrue);
    expect(disk.events, ['mount']);
    disk.probe = Future.value(false);
    await expectLater(connection.verifyCleanup!(), throwsStateError);
    disk.probe = null;
    writing.complete();
    await operation;
    await locking;
    await expectLater(connection.verifyCleanup!(), throwsStateError);
    expect(disk.events, ['mount', 'flushed', 'unmount']);
  });

  test(
    'cleanup cannot outlive its session or cross into a new unlock',
    () async {
      final first = await vault.initialize(
        password,
        server: server,
        token: token,
      );
      await vault.saveServer(first);
      final pending = Completer<bool>();
      disk.probe = pending.future;
      final verification = vault.requireCleanupStorage(first);
      await vault.lock();
      disk.probe = null;
      final second = await vault.unlock(password, token: 'next');
      pending.complete(true);
      await expectLater(verification, throwsStateError);
      await expectLater(vault.requireCleanupStorage(first), throwsStateError);
      await vault.requireStorage(second);
      await vault.requireCleanupStorage(second);
    },
  );

  test('dispose drains outstanding cleanup on the same mount', () async {
    late VaultSession session;
    late VaultController active;
    active = VaultController(
      runtime: runtime,
      storage: disk,
      onBeforeUnmount: () async {
        await expectLater(active.requireStorage(session), throwsStateError);
        await active.requireCleanupStorage(session);
        disk.events.add('recovered');
      },
    );
    session = await active.initialize(password, server: server, token: token);
    active.dispose();
    await active.lock();
    expect(session.token, isEmpty);
    expect(disk.events, ['mount', 'recovered', 'unmount']);
    await expectLater(active.requireCleanupStorage(session), throwsStateError);
  });

  testWidgets('pausing closes the session and resume cannot reopen it', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await vault.initialize(password, server: server, token: token);
    });
    await tester.pumpWidget(
      VaultGuard(
        controller: vault,
        onUnlock: () => fail('unexpected unlock'),
        child: const SizedBox(),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(vault.session, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(vault.session, isNull);
    expect(disk.events, ['mount', 'close', 'unmount']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('busy volume blocks the ordinary UI until retry succeeds', (
    tester,
  ) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: temp, storage: disk),
      ),
    );
    final controller = tester
        .widget<VaultGuard>(find.byType(VaultGuard))
        .controller;
    await tester.runAsync(() async {
      await controller.initialize(password, server: server, token: token);
    });
    disk.refuse = true;
    await _shortcut(tester, LogicalKeyboardKey.f12);
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isTrue);
    expect(find.text('Open a library'), findsNothing);
    expect(
      find.textContaining('Files may still be accessible'),
      findsOneWidget,
    );
    expect(find.textContaining(server.host), findsNothing);
    expect(find.textContaining(token), findsNothing);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.cancel);
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isTrue);
    await _shortcut(tester, LogicalKeyboardKey.f9);
    await tester.pumpAndSettle();
    expect(find.text('Passphrase'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    disk.refuse = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isFalse);
    expect(find.text('Open a library'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await tester.pumpWidget(const SizedBox());
  });

  test('busy clients must finish cleanup before a retry can unmount', () async {
    await vault.initialize(password, server: server, token: token);
    disk.busy = true;
    await expectLater(vault.lock(), throwsStateError);
    expect(disk.events, ['mount', 'close']);
    expect(vault.session, isNull);
    expect(runtime.locked, isTrue);
    expect(vault.cleanupRequired, isTrue);
    disk.busy = false;
    await vault.lock();
    expect(disk.events, ['mount', 'close', 'close', 'unmount']);
    expect(vault.cleanupRequired, isFalse);
  });

  test(
    'rechecks the connection address from disk before exposing tokens',
    () async {
      final config = File(p.join(temp.path, 'connection.json'));
      await config.writeAsString('{"server":"http://library.invalid"}');
      await expectLater(vault.unlock(password, token: token), throwsStateError);
      expect(vault.session, isNull);
      expect(runtime.locked, isTrue);
      expect(vault.failure, isNot(contains('library.invalid')));
      expect(disk.events, ['mount', 'unmount']);
    },
  );

  test(
    'rejects plaintext remote addresses and weak initial passphrases',
    () async {
      for (final uri in [
        'http://example.org',
        'https://token@example.org',
        'https://example.org/?token=test',
      ]) {
        await expectLater(
          vault.initialize(password, server: Uri.parse(uri), token: token),
          throwsFormatException,
        );
      }
      await expectLater(
        vault.initialize('weak', server: server, token: token),
        throwsFormatException,
      );
      expect(disk.events, isEmpty);
    },
  );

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
    'mount parsing distinguishes exact escaped paths and directory prefixes',
    () {
      const mounts =
          r'101 90 0:5 / /tmp/A\040B rw - fuse.gocryptfs gocryptfs rw';
      expect(DesktopVaultStorage.mountedLinux(mounts, '/tmp/A B'), isTrue);
      expect(DesktopVaultStorage.mountedLinux(mounts, '/tmp/A'), isFalse);
      final replacement = mounts.replaceFirst('101', '103');
      expect(
        DesktopVaultStorage.linuxMountIdentity(mounts, '/tmp/A B'),
        isNot(DesktopVaultStorage.linuxMountIdentity(replacement, '/tmp/A B')),
      );
      expect(
        () => DesktopVaultStorage.mountedLinux(
          '$mounts\n$replacement',
          '/tmp/A B',
        ),
        throwsStateError,
      );
    },
  );

  test('reused Linux device and mount IDs cannot identify a new volume', () {
    const path = '/tmp/mounted';
    const row =
        '101 90 0:5 / /tmp/mounted rw shared:7 - fuse.gocryptfs local-one rw';
    String? identity(String table, {String? source}) =>
        DesktopVaultStorage.linuxMountIdentity(
          table,
          path,
          expectedSource: source,
        );
    final original = identity(row, source: 'local-one');
    expect(original, isNotNull);
    expect(identity(row), original);
    final replacement = row.replaceFirst('local-one', 'local-two');
    expect(identity(replacement), isNot(original));
    expect(() => identity(replacement, source: 'local-one'), throwsStateError);
    expect(
      () => identity(
        row.replaceFirst('fuse.gocryptfs', 'tmpfs'),
        source: 'local-one',
      ),
      throwsStateError,
    );
    expect(
      () => identity(row.replaceFirst(' / ', ' /subdir '), source: 'local-one'),
      throwsStateError,
    );
    expect(() => identity(row.split(' - ').first), throwsStateError);
  });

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

  testWidgets(
    'native D-pad and A trigger the hidden sequence without confirming a button',
    (tester) async {
      final pad = NativePad(tester);
      var reveals = 0;
      var confirmations = 0;
      await tester.pumpWidget(
        VaultGuard(
          controller: vault,
          onUnlock: () => reveals++,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event.logicalKey == LogicalKeyboardKey.gameButtonA) {
                  confirmations++;
                }
                return KeyEventResult.handled;
              },
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pump();
      for (final name in [
        'dpadUp',
        'dpadUp',
        'dpadDown',
        'dpadDown',
        'dpadLeft',
        'dpadRight',
        'dpadLeft',
        'dpadRight',
        'a',
      ]) {
        await pad.tap(name);
      }
      expect(reveals, 1);
      expect(confirmations, 0);
      await pad.tap('a');
      expect(confirmations, 1);
    },
    skip: !useNativeGamepad,
  );

  testWidgets(
    'the hidden keyboard sequence dispatches unlock without a visible control',
    (tester) async {
      var reveals = 0;
      var locks = 0;
      await tester.pumpWidget(
        VaultGuard(
          controller: vault,
          onLock: () {
            locks++;
          },
          onUnlock: () {
            reveals++;
          },
          child: const SizedBox(),
        ),
      );
      expect(reveals, 0);
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(key);
      }
      expect(reveals, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f12);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(locks, 1);
      await tester.pumpWidget(const SizedBox());
      expect(locks, 1);
    },
  );
}
