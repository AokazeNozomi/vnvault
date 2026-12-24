import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/storage.dart';
import 'package:vnvault/features/vault/vault.dart';
import 'package:vnvault/features/vault/windows_job.dart';

class _Disk implements VaultStorage {
  _Disk(this.directory);
  final Directory directory;
  final events = <String>[];
  bool refuse = false;
  bool busy = false;
  Completer<void>? gate;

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
    runtime = GameRuntime(private: true);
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
    await temp.delete(recursive: true);
  });

  test('disconnects before unmount and never writes the API token', () async {
    final first = await vault.initialize(
      password,
      server: server,
      token: token,
    );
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
      await vault.initialize(password, server: server, token: token);
      disk.refuse = true;
      await expectLater(vault.lock(), throwsStateError);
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
