import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/sleep_watch.dart';
import 'package:vnvault/features/vault/vault_controller.dart';

import '../../support/fakes.dart';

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
    temp = await Directory.systemTemp.createTemp('vnvault-');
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
      await expectLater(
        vault.unlock(password, token: token),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'sanitized message',
            isNot(contains('library.invalid')),
          ),
        ),
      );
      expect(vault.session, isNull);
      expect(runtime.locked, isTrue);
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
}
