import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:vnvault/features/vault/storage.dart';

/// Invoke with tool/test-linux-mount.sh, which sets disposable paths.
Future<void> main() async {
  final workspace = Platform.environment['XDG_RUNTIME_DIR'];
  final cipher = Platform.environment['VNV_STORAGE_ROOT'];
  if (!Platform.isLinux ||
      workspace == null ||
      !RegExp(r'^/tmp/vnvault-mount-[a-zA-Z0-9]+/runtime dir$')
          .hasMatch(workspace) ||
      cipher != '${Directory(workspace).parent.path}/encrypted' ||
      !DesktopVaultStorage.available ||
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
    if (DesktopVaultStorage.mountedLinux(info, path) != expected) {
      throw StateError('Unexpected mount state');
    }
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
  } finally {
    await storage.unmount();
  }
  await expectMounted(false);
  stdout.writeln('Linux mount, busy retry, wrong password and reopen passed.');
}
