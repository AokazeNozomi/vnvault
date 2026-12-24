import 'dart:io';

import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_host/linux_game.dart';

({int parent, String state})? _task(int id) {
  try {
    final stat = File('/proc/$id/stat').readAsStringSync();
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    return (parent: int.parse(fields[1]), state: fields[0]);
  } on FileSystemException catch (error) {
    if (error.osError?.errorCode == 2 || error.osError?.errorCode == 3) {
      return null;
    }
    rethrow;
  }
}

/// Inspect the stopped tree independently of the supervisor's signal logic.
Set<int> _verifyPaused(int leader) {
  final worker = _task(leader)!.parent;
  final tasks = <int, ({int parent, String state})>{};
  for (final item in Directory('/proc').listSync(followLinks: false)) {
    final id = int.tryParse(item.path.split('/').last);
    if (id == null) continue;
    final task = _task(id);
    if (task != null && task.state != 'Z') tasks[id] = task;
  }
  final tree = {worker};
  var size = 0;
  while (size != tree.length) {
    size = tree.length;
    for (final task in tasks.entries) {
      if (tree.contains(task.value.parent)) tree.add(task.key);
    }
  }
  tree.remove(worker);
  if (!tree.contains(leader) ||
      tree.length < 2 ||
      tree.any((id) => tasks[id]!.state != 'T')) {
    throw StateError('Expected a stopped Wine editor and its helpers');
  }
  return tree;
}

/// Launch Wine's bundled editor under a dedicated virtual display. Never take
/// a user-supplied executable or touch the default Wine or Steam prefix.
Future<void> main(List<String> args) async {
  if (args.firstOrNull == supervisorFlag) return superviseGame(args.sublist(1));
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
    late final Set<int> paused;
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
      paused = _verifyPaused(game.id);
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
      if (_task(game.id)?.state == 'T') {
        throw StateError('Wine editor did not resume');
      }
    } finally {
      await game.stop();
      await game.exitCode.timeout(const Duration(seconds: 5));
    }
    for (final id in paused) {
      final task = _task(id);
      if (task != null && task.state != 'Z') {
        throw StateError('A Wine helper survived game shutdown');
      }
    }
    stdout.writeln(
      'Wine editor window, suspend, resume and stop passed '
      'for ${paused.length} processes.',
    );
  } finally {
    if (await Directory(prefix).exists()) {
      // A clean tree shutdown also ends wineserver. Its -k operation exits
      // nonzero if there is no server to kill. Wait for confirmed exit below.
      await Process.run('wineserver', ['-k'], environment: env);
      await wine('wineserver', ['-w']);
    }
    await root.delete(recursive: true);
  }
}
