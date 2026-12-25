import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:vnvault/features/vault/sleep_watch.dart';

/// Exercise the real socket and stream callbacks on a disposable bus. Never
/// request a name, send a sleep signal or stop a process on the system bus.
Future<void> main() async {
  if (!Platform.isLinux) throw UnsupportedError('Linux only');
  final root = await Directory('/tmp').createTemp('vnvault-sleep-');
  final address = 'unix:path=${root.path}/bus';
  Process? child;
  DBusClient? service;
  SleepWatch? current;
  try {
    final daemon = child = await Process.start('/usr/bin/dbus-daemon', [
      '--session',
      '--nopidfile',
      '--nofork',
      '--address=$address',
      '--print-address=1',
    ]);
    unawaited(daemon.stderr.drain<void>());
    final bound = await daemon.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 5));
    if (!bound.startsWith('$address,guid=')) {
      throw StateError('Unexpected bus address');
    }
    DBusClient client() => DBusClient(DBusAddress(address));
    const name = 'org.freedesktop.login1';
    final login = service = client();
    var locks = 0;
    late Completer<void> locked;

    Future<void> open({required bool expectReady}) async {
      locked = Completer<void>();
      final watch = current = SleepWatch.onBus(client(), () {
        locks++;
        locked.complete();
      });
      if (await watch.ready != expectReady ||
          locked.isCompleted == expectReady) {
        throw StateError('Unexpected session state');
      }
    }

    Future<void> expectLock() =>
        locked.future.timeout(const Duration(seconds: 5));
    Future<void> sleep(bool value) => login.emitSignal(
      path: DBusObjectPath('/org/freedesktop/login1'),
      interface: 'org.freedesktop.login1.Manager',
      name: 'PrepareForSleep',
      values: [DBusBoolean(value)],
    );

    await open(expectReady: false);
    if (await login.requestName(name) != DBusRequestNameReply.primaryOwner) {
      throw StateError('No isolated login manager');
    }
    await open(expectReady: true);
    await sleep(false);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    if (locked.isCompleted) throw StateError('Wake locked the session');
    await sleep(true);
    await expectLock();

    await open(expectReady: true);
    await login.releaseName(name);
    await expectLock();
    await login.requestName(name);
    await open(expectReady: true);
    if (!daemon.kill()) throw StateError('Could not stop private bus');
    await daemon.exitCode.timeout(const Duration(seconds: 5));
    child = null;
    await expectLock();
    await open(expectReady: false);
    if (locks != 5) throw StateError('Expected exactly one lock per session');
    stdout.writeln(
      'Linux sleep, wake, manager loss, bus loss and startup passed.',
    );
  } finally {
    current?.dispose();
    await service?.close();
    if (child != null) {
      child.kill();
      await child.exitCode.timeout(const Duration(seconds: 5));
    }
    await root.delete(recursive: true);
  }
}
