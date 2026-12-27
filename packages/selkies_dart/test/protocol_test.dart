import 'dart:convert';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  test('SelkiesAuth implements value equality and hashCode', () {
    final anonA = SelkiesAnonymousAuth();
    final anonB = const SelkiesAnonymousAuth();
    expect(anonA, anonB);
    expect(anonA.hashCode, anonB.hashCode);

    final tokenA = SelkiesTokenAuth('abc');
    final tokenB = SelkiesTokenAuth('abc');
    final tokenC = SelkiesTokenAuth('xyz');
    expect(tokenA, tokenB);
    expect(tokenA.hashCode, tokenB.hashCode);
    expect(tokenA, isNot(tokenC));

    final basicA = SelkiesBasicAuth(username: 'u', password: 'p');
    final basicB = SelkiesBasicAuth(username: 'u', password: 'p');
    final basicC = SelkiesBasicAuth(username: 'u', password: 'q');
    expect(basicA, basicB);
    expect(basicA.hashCode, basicB.hashCode);
    expect(basicA, isNot(basicC));

    expect(anonA, isNot(tokenA));
    expect(tokenA, isNot(basicA));
    expect(basicA, isNot(anonA));
  });

  test('WebRTC data-channel helpers match Selkies wire format', () {
    expect(selkiesPointerChannelLabel, 'pointer');

    final commands = selkiesWebRtcStartupCommands(
      frameRate: SelkiesFrameRate.fps60,
    );
    expect(commands, hasLength(3));
    expect(jsonDecode(commands[0].substring('SETTINGS,'.length)), {
      'displayId': 'primary',
      'framerate': 60,
    });
    expect(commands[1], 'r,1280x800');
    expect(commands[2], 'START_VIDEO');

    expect(
      selkiesPong(DateTime.fromMillisecondsSinceEpoch(1700000000500)),
      'pong,1700000000.5',
    );
  });

  test('parseSelkiesDataChannelMessage parses ping and mk_access events', () {
    expect(
      parseSelkiesDataChannelMessage(jsonEncode({'type': 'ping'})),
      isA<SelkiesPingEvent>(),
    );
    expect(
      parseSelkiesDataChannelMessage(
        jsonEncode({
          'type': 'system',
          'data': {'action': 'mk_access,1'},
        }),
      ),
      const SelkiesInputAccessEvent(true),
    );
    expect(
      parseSelkiesDataChannelMessage(
        jsonEncode({
          'type': 'system',
          'data': {'action': 'mk_access,0'},
        }),
      ),
      const SelkiesInputAccessEvent(false),
    );

    expect(parseSelkiesDataChannelMessage('not json'), isNull);
    expect(parseSelkiesDataChannelMessage('[1,2,3]'), isNull);
    expect(
      parseSelkiesDataChannelMessage(jsonEncode({'type': 'other'})),
      isNull,
    );
    expect(
      parseSelkiesDataChannelMessage(
        jsonEncode({
          'type': 'system',
          'data': {'action': 'other'},
        }),
      ),
      isNull,
    );
    expect(parseSelkiesDataChannelMessage('a' * (1024 * 1024 + 1)), isNull);
  });
}
