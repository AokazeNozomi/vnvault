import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:serverpod_client/serverpod_client.dart'
    show ServerpodClientException;
import 'package:test/test.dart';
import 'package:vnvault_client/vnvault_client.dart';

class _Key implements ClientAuthKeyProvider {
  _Key(this.name);
  final String name;
  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment[name]!}';
}

void main() {
  const rpc = 'http://127.0.0.1:8080/';
  const web = 'http://127.0.0.1:8082';
  final isolated = Platform.environment['VNVAULT_TEST_SESSIONS'] == '1';
  Client connect(String name) {
    final client = Client(rpc)..authKeyProvider = _Key(name);
    addTearDown(client.close);
    return client;
  }

  test(
    'admin assets and authenticated byte ranges on the same web server',
    () async {
      final root = await http.get(Uri.parse('$web/'));
      expect(root.body.trim(), 'web fixture');
      final user = connect('API_KEY');
      final build =
          jsonDecode(await user.build.manifest(1, '')) as Map<String, dynamic>;
      final file = Uri.parse('$web/api/v1/files/${build['build']}/0');
      expect((await http.get(file)).statusCode, 401);
      final headers = {
        'authorization': (await _Key('API_KEY').authHeaderValue)!,
        'range': 'bytes=5-',
      };
      final result = await http.get(file, headers: headers);
      expect(result.statusCode, 206);
      expect(result.body, 'data');
      expect(
        (await http.get(
          file.replace(path: '/api/v1/files/unknown/0'),
          headers: headers,
        )).statusCode,
        403,
      );
    },
    skip: !isolated,
  );
  test(
    'host-agent and user have separate scopes and exchange rotated leases',
    () async {
      final user = connect('API_KEY');
      final agent = connect('HOST_AGENT_KEY');
      await expectLater(
        agent.play.hosts(),
        throwsA(isA<ServerpodClientException>()),
      );
      await expectLater(
        user.hostAgent.poll('test', '{}'),
        throwsA(isA<ServerpodClientException>()),
      );
      Future<Map<String, dynamic>> poll(
        String state, {
        String? ack,
        String? token,
      }) async => jsonDecode(
        await agent.hostAgent.poll(
          'test',
          jsonEncode({
            'secret': Platform.environment['HOST_SECRET']!,
            'state': state,
            'entryId': state == 'idle' ? null : 1,
            'ack': ack,
            'token': token,
          }),
        ),
      ) as Map<String, dynamic>;
      var state = 'idle';
      await poll(state);
      expect(await user.play.hosts(), contains('"online":true'));
      Future<String> generation() async {
        final hosts = jsonDecode(await user.play.hosts()) as List<dynamic>;
        final host = hosts.cast<Map<String, dynamic>>().singleWhere(
          (row) => row['id'] == 'test',
        );
        expect(host['state'], state);
        expect(host['online'], isTrue);
        return host['generation'] as String;
      }

      Future<Map<String, dynamic>> control(String op, String next) async {
        final command = op == 'start' || op.startsWith('detach:')
            ? op
            : '$op:${await generation()}';
        final result = user.play.control('test', 1, command);
        for (var i = 0; i < 40; i++) {
          final cmd = await poll(state);
          if (cmd.isNotEmpty) {
            expect(cmd['action'], op.startsWith('detach:') ? 'detach' : op);
            state = next;
            await poll(
              state,
              ack: cmd['command'] as String,
              token: 'token-$op',
            );
            return jsonDecode(await result) as Map<String, dynamic>;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        throw StateError('Agent received no command');
      }

      final initial = await control('start', 'waiting');
      final firstGeneration = await generation();
      final secret = Platform.environment['HOST_SECRET']!;
      Future<String> history() =>
          agent.hostAgent.sync('test', secret, 1, '{"op":"history"}');
      expect(
        jsonDecode(await history()),
        jsonDecode(await user.save.sync(1, '{"op":"history"}')),
      );
      await control('detach:${initial['lease']}', 'suspended');
      final next = await control('resume', 'waiting');
      expect(initial['lease'], isNot(next['lease']));
      expect(next['token'], 'token-resume');
      final resumed = await generation();
      expect(resumed, isNot(firstGeneration));
      await expectLater(
        user.play.control('test', 1, 'stop:$firstGeneration'),
        throwsA(isA<ServerpodClientException>()),
      );
      expect(await generation(), resumed);
      expect(
        await user.play.control('test', 1, 'detach:${initial['lease']}'),
        contains('superseded'),
      );
      await control('stop', 'idle');
      await expectLater(history(), throwsA(isA<ServerpodClientException>()));
    },
    skip: !isolated,
  );
}
