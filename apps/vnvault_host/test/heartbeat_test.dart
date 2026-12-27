import 'dart:async';

import 'package:test/test.dart';
import 'package:vnvault_host/src/heartbeat.dart';

void main() {
  const interval = Duration(milliseconds: 5);

  test('normal commands complete with no extra polls', () async {
    final ack = await withCommandHeartbeat(
      () async => 'done',
      () async => fail('Unexpected heartbeat'),
    );
    expect(ack, 'done');
  });

  for (final action in ['detach', 'stop', 'resume']) {
    test(
      'slow exit retains the save grant and resolves a racing $action',
      () async {
        final done = Completer<void>();
        var polls = 0;
        var finishes = 0;
        final response = await finishWithHeartbeat(
          entry: 42,
          finish: () {
            finishes++;
            return done.future;
          },
          poll: () async {
            if (++polls == 1) return {};
            if (polls == 4) done.complete();
            return {'entryId': 42, 'action': action, 'command': 'issued'};
          },
          interval: interval,
        );
        expect(finishes, 1);
        expect(polls, 4);
        expect(response, {
          'ack': 'issued',
          if (action == 'resume') 'failed': true,
        });
      },
    );
  }

  test('slow work remains single and waits for the last poll', () async {
    final operation = Completer<String>();
    var executions = 0;
    var polls = 0;
    var polling = false;
    final ack = await withCommandHeartbeat(
      () {
        executions++;
        return operation.future;
      },
      () async {
        expect(polling, isFalse);
        polling = true;
        if (++polls == 3) operation.complete('done');
        await Future<void>.delayed(interval * 2);
        polling = false;
      },
      interval: interval,
    );
    expect(ack, 'done');
    expect(executions, 1);
    expect(polls, 3);
    expect(polling, isFalse);
  });

  test('lost grant awaits in-flight cleanup and never acknowledges', () async {
    final operation = Completer<String>();
    final attempted = Completer<void>();
    var complete = false;
    final result = withCommandHeartbeat(() => operation.future, () async {
      attempted.complete();
      throw StateError('Grant lost');
    }, interval: interval).whenComplete(() => complete = true);
    final check = expectLater(result, throwsStateError);
    await attempted.future;
    await Future<void>.delayed(interval);
    expect(complete, isFalse);
    operation.complete('ignored');
    await check;
    expect(complete, isTrue);
  });
}
