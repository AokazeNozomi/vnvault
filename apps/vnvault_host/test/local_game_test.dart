@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/test_folder.dart';

void main() {
  test('failed spawn is distinguishable from a worker crash', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'bin/local_game.dart',
      '/missing-vnvault-test-command',
    ]);
    expect(result.exitCode, 1);
    expect(result.stdout, 'failed\n');
    expect(result.stderr, isEmpty);
  });

  for (final end in ['stop', 'eof', 'natural']) {
    test('local worker waits for the detached game until $end', () async {
      final root = testFolder('vnvault-local-');
      final marker = File('${root.path}/pid');
      final boot = File('${root.path}/bootstrap');
      final worker = await Process.start(
        Platform.resolvedExecutable,
        [
          'bin/local_game.dart',
          '/bin/sh',
          '-c',
          r'''
echo $$ > "$1/bootstrap"
# Game output cannot impersonate the supervisor.
echo stopped
/usr/bin/setsid /bin/sh -c '
  test "$PROBE" = "$2" || exit 1
  echo $$ > "$1/pid"
  while [ ! -e "$1/done" ]; do sleep .05; done
' game "$1" "$2" &
''',
          'bootstrap',
          root.path,
          'space ; literal',
        ],
        environment: {'PROBE': 'space ; literal'},
      );
      final events = StreamIterator(
        worker.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      unawaited(worker.stderr.drain<void>());
      addTearDown(() async {
        await worker.stdin.close();
        await events.cancel();
        await worker.exitCode;
      });
      expect(await events.moveNext(), isTrue);
      expect(events.current, 'ready');
      await until(
        () =>
            marker.existsSync() &&
            marker.lengthSync() > 0 &&
            boot.existsSync() &&
            boot.lengthSync() > 0,
        reason: 'Detached game and bootstrap markers should appear',
      );
      final child = int.parse(marker.readAsStringSync().trim());
      final leader = int.parse(boot.readAsStringSync().trim());
      await until(
        () => !Directory('/proc/$leader').existsSync(),
        reason: 'Bootstrap leader should exit',
      );
      expect(Directory('/proc/$child').existsSync(), isTrue);
      switch (end) {
        case 'stop':
          worker.stdin.writeln('stop');
        case 'eof':
          await worker.stdin.close();
        case 'natural':
          await File('${root.path}/done').create();
      }
      expect(await events.moveNext(), isTrue);
      expect(events.current, 'stopped');
      expect(await events.moveNext(), isFalse);
      expect(await worker.exitCode, 0);
      expect(Directory('/proc/$child').existsSync(), isFalse);
    });
  }
}
