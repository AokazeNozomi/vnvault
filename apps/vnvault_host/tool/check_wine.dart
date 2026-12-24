import 'dart:io';

import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_host/linux_game.dart';

/// Launch Wine's bundled editor under a dedicated virtual display. Never take
/// a user-supplied executable or touch the default Wine or Steam prefix.
Future<void> main() async {
  if (!Platform.isLinux || Platform.environment['DISPLAY'] == null) {
    throw StateError('Run on a disposable Linux display with Wine and X11');
  }
  final root = await Directory.systemTemp.createTemp('vnvault-wine-');
  final prefix = '${root.path}/test prefix';
  final env = {'WINEPREFIX': prefix, 'WINEDEBUG': '-all'};
  Future<void> wine(String program, List<String> args) async {
    final result = await Process.run(program, args, environment: env);
    if (result.exitCode != 0) throw StateError('$program failed');
  }

  try {
    await wine('wineboot', ['--init']);
    await wine('wineserver', ['-w']);
    final title = HostedTitle.parse({
      'runner': 'wine',
      'prefix': prefix,
      'executable': '$prefix/drive_c/windows/system32/notepad.exe',
    });
    final game = await LinuxGame.start(
      title.command,
      environment: {...title.environment, 'WINEDEBUG': '-all'},
      workingDirectory: title.directory,
    );
    try {
      await game.resume();
      var ready = false;
      for (var i = 0; i < 100; i++) {
        final tree = await Process.run('xwininfo', ['-root', '-tree']);
        if (tree.stdout.toString().toLowerCase().contains('notepad')) {
          ready = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (!ready) throw StateError('No Wine editor window appeared');
      await game.suspend();
      final status = await File('/proc/${game.id}/status').readAsString();
      if (!RegExp(
            r'^Name:\s+notepad',
            caseSensitive: false,
            multiLine: true,
          ).hasMatch(status) ||
          !RegExp(r'^State:\s+T', multiLine: true).hasMatch(status)) {
        throw StateError('Editor process did not stop');
      }
      await game.resume();
    } finally {
      await game.stop();
      await game.exitCode.timeout(const Duration(seconds: 5));
    }
    stdout.writeln('Wine editor window, suspend, resume and stop passed.');
  } finally {
    if (await Directory(prefix).exists()) {
      await wine('wineserver', ['-k']);
      await wine('wineserver', ['-w']);
    }
    await root.delete(recursive: true);
  }
}
