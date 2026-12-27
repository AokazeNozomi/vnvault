import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/features/vault/sleep_watch.dart';

void main() {
  const login = 'org.freedesktop.login1';
  late StreamController<bool> sleep;
  late StreamController<DBusNameOwnerChangedEvent> owners;
  late Future<String?> Function() read;
  late int locks, closes, probes;

  setUp(() {
    sleep = StreamController<bool>();
    owners = StreamController<DBusNameOwnerChangedEvent>();
    read = () async => ':1.5';
    locks = closes = probes = 0;
  });

  SleepWatch start() => SleepWatch(
    preparing: sleep.stream,
    owners: owners.stream,
    readOwner: () {
      probes++;
      return read();
    },
    disconnect: () async {
      closes++;
    },
    lock: () => locks++,
  );

  test('only sleep locks a healthy session and closes once', () async {
    final watch = start();
    expect(await watch.ready, isTrue);
    owners.add(const DBusNameOwnerChangedEvent('org.example.Other'));
    sleep.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(probes, 2);
    expect(locks, 0);
    sleep.add(true);
    sleep.add(true);
    await Future<void>.delayed(Duration.zero);
    watch.dispose();
    expect(locks, 1);
    expect(probes, 2);
    expect(closes, 1);
    expect(sleep.hasListener || owners.hasListener, isFalse);
  });

  test('an owner change locks even between two health checks', () async {
    expect(await start().ready, isTrue);
    owners.add(const DBusNameOwnerChangedEvent(login, oldOwner: ':1.5'));
    owners.add(const DBusNameOwnerChangedEvent(login, newOwner: ':1.6'));
    await Future<void>.delayed(Duration.zero);
    expect(locks, 1);
    expect(closes, 1);
    expect(probes, 2);
  });

  for (final replacement in [null, '', ':1.7']) {
    testWidgets('silent owner loss or replacement ($replacement) locks', (
      tester,
    ) async {
      expect(await start().ready, isTrue);
      read = () async => replacement;
      await tester.pump(const Duration(seconds: 1));
      expect(locks, 1);
      expect(sleep.hasListener || owners.hasListener, isFalse);
    });
  }

  testWidgets('a silent bus disconnect locks on the next probe', (
    tester,
  ) async {
    expect(await start().ready, isTrue);
    read = () async => throw StateError('closed socket');
    await tester.pump(const Duration(seconds: 1));
    expect(locks, 1);
    expect(sleep.hasListener || owners.hasListener, isFalse);
  });

  testWidgets('a stalled owner query locks once without queuing more', (
    tester,
  ) async {
    expect(await start().ready, isTrue);
    final pending = Completer<String?>();
    read = () => pending.future;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(probes, 3);
    expect(locks, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(locks, 1);
    expect(sleep.hasListener || owners.hasListener, isFalse);
    pending.complete(':1.8');
    await tester.pump();
    expect(locks, 1);
  });

  test('late failures cannot lock a later session', () async {
    final pending = Completer<String?>();
    read = () => pending.future;
    final watch = start();
    watch.dispose();
    pending.completeError(StateError('late failure'));
    expect(await watch.ready, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(locks, 0);
    expect(closes, 1);
  });

  test('a missing login service locks on opening', () async {
    read = () async => null;
    expect(await start().ready, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(sleep.hasListener || owners.hasListener, isFalse);
    expect(locks, 1);
    expect(closes, 1);
  });

  test('a broken signal stream locks before the next poll', () async {
    expect(await start().ready, isTrue);
    sleep.addError(StateError('invalid signal'));
    await Future<void>.delayed(Duration.zero);
    expect(locks, 1);
    expect(closes, 1);
  });

  test('an ended owner stream locks before the next poll', () async {
    expect(await start().ready, isTrue);
    await owners.close();
    await Future<void>.delayed(Duration.zero);
    expect(locks, 1);
    expect(closes, 1);
  });

  test('a manager replaced while attaching never becomes ready', () async {
    read = () async => probes == 1 ? ':1.5' : ':1.6';
    expect(await start().ready, isFalse);
    expect(locks, 1);
    expect(sleep.hasListener || owners.hasListener, isFalse);
  });

  test('a failed connection has no listeners to tear down', () async {
    read = () async => throw StateError('connection refused');
    expect(await start().ready, isFalse);
    expect(locks, 1);
    expect(sleep.hasListener || owners.hasListener, isFalse);
  });
}
