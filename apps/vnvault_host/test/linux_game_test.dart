@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_host/linux_game.dart';
import 'package:vnvault_host/src/game_supervisor.dart' show childSignal;

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw TimeoutException('Timed out waiting for the fixture');
}

String? _state(int id) {
  try {
    final stat = File('/proc/$id/stat').readAsStringSync();
    final state = stat[stat.lastIndexOf(')') + 2];
    return state == 'Z' ? null : state;
  } on FileSystemException {
    return null;
  }
}

void main() {
  test('a stalled bootstrap retains its failed shutdown for close', () async {
    late LinuxGame worker;
    await expectLater(
      LinuxGame.start(
        ['/bin/true'],
        onSpawned: (game) async {
          worker = game;
          final signal = childSignal(game.supervisorPid, pid);
          addTearDown(() async {
            signal(ProcessSignal.sigcont);
            await game.exitCode.timeout(const Duration(seconds: 8));
          });
          signal(ProcessSignal.sigstop);
          await _waitFor(() => _state(game.supervisorPid) == 'T');
          throw StateError('Interrupted registration');
        },
      ),
      throwsA(isA<TimeoutException>()),
    );
    // A second stop from the retained handle must not silently succeed.
    await expectLater(worker.stop(), throwsA(isA<TimeoutException>()));
  });

  test('an immediate foreground exit also has a clean shutdown', () async {
    final quick = await LinuxGame.start(['/bin/true']);
    addTearDown(quick.stop);
    await quick.resume();
    expect(await quick.exitCode.timeout(const Duration(seconds: 8)), 0);
  });

  group('detached helper', () {
    late Directory root;
    late File child;
    late File tick;
    late LinuxGame game;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('vnvault-process-');
      child = File('${root.path}/helper.pid');
      tick = File('${root.path}/clock');
      addTearDown(() async {
        if (child.existsSync()) {
          final id = int.parse(child.readAsStringSync().trim());
          if (_state(id) != null &&
              File('/proc/$id/cmdline')
                  .readAsStringSync()
                  .contains(root.path)) {
            Process.killPid(id, ProcessSignal.sigkill);
          }
        }
        await root.delete(recursive: true);
      });
      // This helper starts a second session, outlives a short-lived launcher,
      // and ignores TERM. Neither a process-group signal nor a leader-only
      // check can prove that it stopped.
      await File('${root.path}/helper').writeAsString(r'''
trap '' TERM
echo $$ > helper.pid
while true; do
  printf . >> clock
  sleep .025
done
''');
      game = await LinuxGame.start([
        '/bin/sh',
        '-c',
        r'''
/usr/bin/setsid /bin/sh "$1/helper" &
while [ ! -e done ]; do sleep .025; done
''',
        'game',
        root.path,
      ], workingDirectory: root.path);
      addTearDown(game.stop);
      expect(child.existsSync(), isFalse);
      await game.resume();
      await _waitFor(() => tick.existsSync() && tick.lengthSync() >= 2);
    });

    test('pause and resume include helpers in a different session', () async {
      final helper = int.parse(child.readAsStringSync().trim());
      await game.suspend();
      expect(_state(game.id), 'T');
      expect(_state(helper), 'T');
      final mark = tick.lengthSync();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(tick.lengthSync(), mark);
      await game.resume();
      await _waitFor(() => tick.lengthSync() > mark);
      await game.suspend();
      await game.stop();
      expect(_state(game.id), isNull);
      expect(_state(helper), isNull);
    });

    test(
      'launcher exit reaps detached helpers before signaling exit',
      () async {
        final helper = int.parse(child.readAsStringSync().trim());
        await File('${root.path}/done').create();
        await game.exitCode.timeout(const Duration(seconds: 8));
        expect(_state(helper), isNull);
      },
    );
  });
}
