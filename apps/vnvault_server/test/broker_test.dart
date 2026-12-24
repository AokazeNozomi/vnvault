import 'dart:convert';

import 'package:test/test.dart';
import 'package:vnvault_server/src/play/broker.dart';

void main() {
  final secret = 'a' * 32;
  const address = 'wss://host.invalid/api/websockets';
  late HostBroker broker;
  var elapsed = 0;
  Map<String, dynamic> report(
    String state, {
    String? ack,
    String? token,
    int entry = 1,
  }) => jsonDecode(
    broker.poll(
      'desk',
      jsonEncode({
        'secret': secret,
        'state': state,
        'entryId': entry,
        'ack': ack,
        'token': token,
      }),
    ),
  ) as Map<String, dynamic>;

  setUp(() {
    elapsed = 0;
    broker = HostBroker(
      jsonEncode([
        {
          'id': 'desk',
          'owner': 'a',
          'name': 'Desk',
          'endpoint': address,
          'secret': secret,
        },
      ]),
      milliseconds: () => elapsed,
    );
    report('idle');
  });

  Future<Map<String, dynamic>> attach(String action) async {
    final reply = broker.control('a', 'desk', 1, action);
    final cmd = report(action == 'start' ? 'idle' : 'running');
    expect(cmd['action'], action == 'start' ? 'start' : 'resume');
    expect(cmd['webRtc'], action.endsWith(':webrtc'));
    report('waiting', ack: cmd['command'] as String, token: 'ephemeral');
    return jsonDecode(await reply) as Map<String, dynamic>;
  }

  test('malformed configuration does not disclose secrets', () {
    expect(
      () => HostBroker('[{"secret":"sentinel"'),
      throwsA(
        predicate<Object>(
          (e) => e is FormatException && !e.toString().contains('sentinel'),
        ),
      ),
    );
  });

  test(
    'save grants require a live session and expire after a transfer stalls',
    () async {
      await attach('start');
      elapsed = 7000;
      expect(broker.saveOwner('desk', secret, 1), 'a');
      elapsed = 14000;
      expect(broker.saveOwner('desk', secret, 1), 'a');
      elapsed = 22000;
      expect(() => broker.saveOwner('desk', secret, 1), throwsStateError);
      expect(report('running')['action'], 'stop');
      expect(() => broker.saveOwner('desk', secret, 1), throwsStateError);
      report('idle');
      await attach('start');
    },
  );

  test(
    'control transfers, stale disconnects and foreign readers cannot interrupt',
    () async {
      final first = await attach('start');
      expect(first['endpoint'], address);
      expect(first['token'], 'ephemeral');
      report('running');
      expect(broker.list('b'), '[]');
      expect(broker.saveOwner('desk', secret, 1), 'a');
      expect(() => broker.saveOwner('desk', 'wrong', 1), throwsStateError);
      expect(() => broker.saveOwner('desk', secret, 2), throwsStateError);
      expect(broker.list('b'), isNot(contains('running')));
      expect(broker.list('a'), isNot(contains('ephemeral')));
      for (final op in ['stop', 'resume', 'takeover', 'start', 'detach']) {
        await expectLater(broker.control('b', 'desk', 1, op), throwsStateError);
      }
      final next = await attach('takeover:webrtc');
      expect(next['lease'], isNot(first['lease']));
      expect(
        await broker.control('a', 'desk', 1, 'detach:${first['lease']}'),
        contains('superseded'),
      );
      final detach = broker.control('a', 'desk', 1, 'detach:${next['lease']}');
      final cmd = report('running');
      expect(cmd['action'], 'detach');
      report('suspended', ack: cmd['command'] as String);
      expect(await detach, contains('suspended'));
      final stop = broker.interrupt('desk', 'stop');
      report('idle', ack: report('suspended')['command'] as String);
      await stop;
      expect(() => broker.saveOwner('desk', secret, 1), throwsStateError);
      expect(broker.list('a'), contains('"entryId":null'));
    },
  );

  test(
    'stale resume cannot take over, and only the latest lease can detach',
    () async {
      final initial = await attach('start');
      for (final state in ['waiting', 'running']) {
        report(state);
        for (final op in ['resume', 'resume:webrtc', 'detach']) {
          await expectLater(
            broker.control('a', 'desk', 1, op),
            throwsStateError,
          );
        }
      }
      final pause = broker.control(
        'a',
        'desk',
        1,
        'detach:${initial['lease']}',
      );
      report('suspended', ack: report('running')['command'] as String);
      await pause;
      await expectLater(
        broker.control('a', 'desk', 1, 'takeover'),
        throwsStateError,
      );
      final resume = broker.control('a', 'desk', 1, 'resume');
      await expectLater(
        broker.control('a', 'desk', 1, 'resume:webrtc'),
        throwsStateError,
      );
      final cmd = report('suspended');
      expect(cmd['action'], 'resume');
      report('waiting', ack: cmd['command'] as String, token: 'fresh');
      await resume;
      await expectLater(
        broker.control('a', 'desk', 1, 'resume'),
        throwsStateError,
      );
    },
  );

  test(
    'reject forged host and mismatched game even with a matching command',
    () async {
      expect(() => broker.poll('desk', '{}'), throwsStateError);
      final reply = broker.control('a', 'desk', 1, 'start');
      final cmd = report('idle');
      expect(
        report(
          'waiting',
          ack: cmd['command'] as String,
          token: 'wrong',
          entry: 2,
        )['action'],
        'stop',
      );
      await expectLater(reply, throwsStateError);
      report('idle');
      expect(report('running')['action'], 'stop');
    },
  );
}
