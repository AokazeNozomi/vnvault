import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:vnvault/features/vault/linux_mount.dart';
import 'package:vnvault/features/vault/vault_storage.dart';

/// Invoke with tool/test-linux-mount.sh, which sets disposable paths.
Future<void> main() async {
  final workspace = Platform.environment['XDG_RUNTIME_DIR'];
  final cipher = Platform.environment['VNV_STORAGE_ROOT'];
  if (!Platform.isLinux ||
      workspace == null ||
      !RegExp(r'^/tmp/vnvault-mount-[a-zA-Z0-9]+/runtime dir$')
          .hasMatch(workspace) ||
      cipher != '${Directory(workspace).parent.path}/encrypted' ||
      !await DesktopVaultStorage.available ||
      await Directory(cipher!).exists()) {
    throw StateError('Use the disposable Linux mount check script.');
  }

  final storage = DesktopVaultStorage();
  final random = Random.secure();
  String sample() =>
      base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  final key = sample();
  final marker = sample();
  final path = '$workspace/vnvault/run';
  final probe = File('$path/probe.txt');

  Future<void> expectMounted(bool expected) async {
    final info = await File('/proc/self/mountinfo').readAsString();
    if (mountedLinux(info, path) != expected) {
      throw StateError('Unexpected mount state');
    }
  }

  Future<void> externalUnmount() async {
    final result = await Process.run('/usr/bin/fusermount3', ['-u', path]);
    if (result.exitCode != 0) throw StateError('External unmount failed');
  }

  Future<void> externalMount() async {
    final other = await Process.start('/usr/bin/gocryptfs', [
      '-q',
      '-nosyslog',
      cipher,
      path,
    ]);
    unawaited(other.stdout.drain<void>());
    unawaited(other.stderr.drain<void>());
    other.stdin.writeln(key);
    await other.stdin.close();
    if (await other.exitCode != 0) throw StateError('Fixture mount failed');
  }

  try {
    await storage.mount(key, initialize: true);
    await expectMounted(true);
    await probe.writeAsString(marker, flush: true);
    final held = await probe.open();
    try {
      var rejected = false;
      try {
        await storage.unmount();
      } on StateError {
        rejected = true;
      }
      if (!rejected) throw StateError('Unmount accepted while busy');
      await expectMounted(true);
    } finally {
      await held.close();
    }
    await storage.unmount();
    await expectMounted(false);
    if (await probe.exists()) throw StateError('Plaintext file left behind');
    await for (final entry in Directory(cipher).list(recursive: true)) {
      if (entry is File &&
          (entry.path.endsWith('/probe.txt') ||
              latin1.decode(await entry.readAsBytes()).contains(marker))) {
        throw StateError('Exposed file name or content');
      }
    }
    var refused = false;
    try {
      await storage.mount(sample(), initialize: false);
    } on StateError {
      refused = true;
    }
    if (!refused) throw StateError('Wrong password accepted');
    await expectMounted(false);
    await storage.mount(key, initialize: false);
    await expectMounted(true);
    if (await probe.readAsString() != marker) throw StateError('Lost data');
    if (!await storage.attached()) throw StateError('Mount not detected');
    await externalUnmount();
    if (await storage.attached()) throw StateError('Removal not detected');
    // Another process remounted the very same data at the same path. The
    // lease holder must neither write to nor unmount that replacement.
    await externalMount();
    try {
      await expectMounted(true);
      if (await storage.attached()) throw StateError('Replacement accepted');
      var refusedRelease = false;
      try {
        await storage.unmount();
      } on StateError {
        refusedRelease = true;
      }
      if (!refusedRelease) throw StateError('Released replacement storage');
      await expectMounted(true);
    } finally {
      await externalUnmount();
    }
    await storage.unmount();

    // Simulate a launcher crash leaving a live mount behind. A new process
    // must never adopt or unmount a volume it did not create.
    await externalMount();
    try {
      await expectMounted(true);
      var adopted = true;
      try {
        await storage.mount(key, initialize: false);
      } on StateError {
        adopted = false;
      }
      if (adopted || await storage.attached()) {
        throw StateError('Adopted foreign storage');
      }
      var released = true;
      try {
        await storage.unmount();
      } on StateError {
        released = false;
      }
      if (released) throw StateError('Reported foreign storage as released');
      await expectMounted(true);
    } finally {
      await externalUnmount();
    }
    await storage.unmount();
    await storage.mount(key, initialize: false);
    if (await probe.readAsString() != marker) throw StateError('Lost data');
  } finally {
    await storage.unmount();
  }
  await expectMounted(false);
  stdout.writeln(
    'Linux mount, busy retry, wrong password, removal, replacement, stale mount and reopen passed.',
  );
}
