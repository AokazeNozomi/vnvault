@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/test_folder.dart';

void main() {
  test('lost response reader stops the game during resume', () async {
    final worker = await Process.start(Platform.resolvedExecutable, [
      'lib/src/game_supervisor.dart',
      '/bin/sleep',
      '30',
    ]);
    final responses = StreamIterator(
      worker.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final errors = utf8.decoder.bind(worker.stderr).join();
    addTearDown(() async {
      await worker.stdin.close();
      await responses.cancel();
      await worker.exitCode;
    });
    expect(await responses.moveNext(), isTrue);
    final leader = int.parse(responses.current);
    // Force a broken reply pipe even on machines where the host normally
    // lives long enough to receive the resume acknowledgement.
    await responses.cancel();
    worker.stdin.writeln('resume');
    final code = await worker.exitCode.timeout(const Duration(seconds: 8));
    expect(code, 0, reason: await errors);
    expect(Directory('/proc/$leader').existsSync(), isFalse);
  });

  test('abrupt host exit also terminates the detached game tree', () async {
    final root = testFolder('vnvault-exit-');
    final display = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => display.close(force: true));
    var connected = false;
    display.listen((request) async {
      if (request.uri.path == '/api/tokens') {
        final tokens = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        connected = tokens.isNotEmpty;
        request.response.write('{}');
      } else {
        expect(request.uri.path, '/api/sessions');
        request.response.write(
          jsonEncode({
            'sessions': [
              if (connected) {'id': 'fixture', 'role': 'controller'},
            ],
          }),
        );
      }
      await request.response.close();
    });
    final witness = await Process.start('/bin/sleep', ['90']);
    addTearDown(() async {
      witness.kill();
      await witness.exitCode;
    });
    final host = await Process.start(
      Platform.resolvedExecutable,
      [
        'test/support/exit_fixture.dart',
        '/bin/sh',
        '-c',
        r'''
if [ -n "$SELKIES_MASTER_TOKEN$HOST_AGENT_KEY$HOST_SECRET" ]; then exit 1; fi
echo $$ > "$1/leader"
/usr/bin/setsid /bin/sh -c 'echo $$ > "$1/child"; exec sleep 90' worker "$1" &
wait
''',
        'fixture',
        root.path,
      ],
      environment: {
        'SELKIES_PORT': '${display.port}',
        'SELKIES_MASTER_TOKEN': 'display-test',
        'HOST_SECRET': 'test-host-only',
        'HOST_AGENT_KEY': 'test-agent-only',
      },
    );
    unawaited(host.stderr.drain<void>());
    unawaited(host.stdout.drain<void>());
    addTearDown(() async {
      host.kill(ProcessSignal.sigkill);
      await host.exitCode;
    });
    host.stdin.writeln('attach');
    final child = File('${root.path}/child');
    final leader = File('${root.path}/leader');
    await until(
      () =>
          child.existsSync() &&
          child.lengthSync() > 0 &&
          leader.existsSync() &&
          leader.lengthSync() > 0,
      timeout: const Duration(seconds: 10),
      interval: const Duration(milliseconds: 20),
      reason: 'Timed out waiting for supervised processes',
    );
    final processes = [
      for (final file in [leader, child])
        int.parse(file.readAsStringSync().trim()),
    ];
    expect(host.kill(ProcessSignal.sigkill), isTrue);
    await host.exitCode;
    await until(
      () => processes.every((id) => !Directory('/proc/$id').existsSync()),
      timeout: const Duration(seconds: 10),
      interval: const Duration(milliseconds: 20),
      reason: 'Timed out waiting for supervised processes to exit',
    );
    expect(Directory('/proc/${witness.pid}').existsSync(), isTrue);
  });
}
