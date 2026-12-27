import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:vnvault/features/vault/vault_storage.dart';

/// Use an operator-configured cppcryptfsctl and running cppcryptfs. Isolate the
/// real user profile by setting the child's two storage paths before startup.
Future<void> main(List<String> args) async {
  if (!Platform.isWindows || !await DesktopVaultStorage.available) {
    stderr.writeln('Requires Windows and a trusted VNV_CRYPT_CTL executable.');
    exitCode = 2;
    return;
  }
  if (args.isEmpty) {
    final ready = await Process.run(Platform.environment['VNV_CRYPT_CTL']!, [
      '--version',
    ]);
    if (ready.exitCode != 0) {
      stderr.writeln('Start a compatible cppcryptfs under this account first.');
      exitCode = 2;
      return;
    }
    final root = await Directory.systemTemp.createTemp('vnvault-cppcryptfs-');
    final result = await Process.run(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), '--probe'],
      environment: {
        'LOCALAPPDATA': root.path,
        'VNV_STORAGE_ROOT': p.join(root.path, 'encrypted'),
      },
    );
    if (result.exitCode != 0) {
      stderr.writeln(
        'Mount check failed. Inspect ${root.path} before cleanup.',
      );
      exitCode = 1;
      return;
    }
    if (!p.equals(root.absolute.path, await root.resolveSymbolicLinks())) {
      throw StateError('Check the test directory manually');
    }
    await root.delete(recursive: true);
    stdout.writeln(
      'Windows mount, busy retry, wrong password and reopen passed.',
    );
    return;
  }

  final root = Directory(Platform.environment['LOCALAPPDATA']!);
  final cipher = Directory(p.join(root.path, 'encrypted'));
  if (args.length != 1 ||
      args.first != '--probe' ||
      !p.equals(root.parent.path, Directory.systemTemp.path) ||
      !RegExp(r'^vnvault-cppcryptfs-[a-zA-Z0-9]+$')
          .hasMatch(p.basename(root.path)) ||
      !p.equals(root.absolute.path, await root.resolveSymbolicLinks()) ||
      Platform.environment['VNV_STORAGE_ROOT'] != cipher.path ||
      !await root.list().isEmpty) {
    throw StateError('Use a fresh disposable directory');
  }

  final random = Random.secure();
  String sample() =>
      base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  final password = sample();
  final marker = sample();
  final storage = DesktopVaultStorage();
  try {
    final mount = await storage.mount(password, initialize: true);
    if (!await storage.attached()) throw StateError('Unverified mount');
    final probe = File(p.join(mount.path, 'probe.txt'));
    await probe.writeAsString(marker, flush: true);
    final held = await probe.open();
    try {
      var busy = false;
      try {
        await storage.unmount();
      } on StateError {
        busy = true;
      }
      if (!busy || !await storage.attached()) {
        throw StateError('Busy mount was released');
      }
    } finally {
      await held.close();
    }
    await storage.unmount();
    if (await probe.exists()) throw StateError('Plaintext left behind');
    await for (final item in cipher.list(recursive: true, followLinks: false)) {
      if (item is File &&
          (p.basename(item.path) == 'probe.txt' ||
              latin1.decode(await item.readAsBytes()).contains(marker))) {
        throw StateError('Exposed file name or content');
      }
    }
    var denied = false;
    try {
      await storage.mount(sample(), initialize: false);
    } on StateError {
      denied = true;
    }
    if (!denied) throw StateError('Wrong password accepted');
    await storage.mount(password, initialize: false);
    if (await probe.readAsString() != marker) throw StateError('Lost data');
  } finally {
    await storage.unmount();
  }
}
