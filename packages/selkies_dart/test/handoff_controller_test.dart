import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../tool/check_handoff_controller.dart';

void main() {
  late HttpServer host;
  late StreamController<String> input;
  late StreamController<String> output;
  late StreamIterator<String> events;
  late List<String> markers;
  late Future<int> result;

  Future<String> next() async {
    expect(await events.moveNext().timeout(const Duration(seconds: 4)), isTrue);
    return events.current;
  }

  setUp(() async {
    host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    input = StreamController<String>();
    output = StreamController<String>();
    markers = [];
    events = StreamIterator(output.stream);
    final endpoint = Uri.parse('ws://127.0.0.1:${host.port}/api/websockets');
    result = HandoffController(endpoint, (line) {
      markers.add(line);
      output.add(line);
    }).run(input.stream);
    expect(await next(), 'ready');
  });

  tearDown(() async {
    await input.close();
    await events.cancel();
    await output.close();
    await host.close(force: true);
  });

  test('requires a grant and three pictures, then clicks only once', () async {
    final video = [4, 17, 0, 1, 0, 0, 5, 0, 3, 32, 0, 1, 1];
    final clicks = <String>[];
    final clicked = Completer<void>();
    final first = Completer<WebSocket>();
    final second = Completer<WebSocket>();
    var connections = 0;
    host.listen((request) async {
      final index = ++connections;
      final token = base64Url
          .encode(utf8.encode('grant-$index'))
          .replaceAll('=', '');
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (offered) {
          expect(offered, contains('selkies.token.$token'));
          return 'selkies';
        },
      );
      socket.listen((dynamic line) {
        if (line is String && line.startsWith('m,')) {
          clicks.add(line);
          if (clicks.length == 2) clicked.complete();
        }
      });
      socket
        ..add('MODE websockets')
        ..add(video)
        ..add(video);
      if (index == 1) {
        first.complete(socket);
      } else {
        socket.add('MK_ACCESS,1');
        second.complete(socket);
      }
    });
    input.add('grant-1');
    final peer = await first.future;
    peer.add(video);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(markers, ['ready']);
    expect(clicks, isEmpty);
    peer.add('MK_ACCESS,1');
    expect(await next(), 'attached');
    await clicked.future.timeout(const Duration(seconds: 2));
    input.add('detach');
    expect(await next(), 'closed');
    input.add('grant-2');
    final nextPeer = await second.future;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(markers, ['ready', 'attached', 'closed']);
    nextPeer.add(video);
    expect(await next(), 'attached');
    input.add('stop');
    expect(await next(), 'closed');
    expect(await result, 0);
    expect(connections, 2);
    expect(clicks, ['m,640,400,1,0', 'm,640,400,0,0']);
    expect(markers, ['ready', 'attached', 'closed', 'attached', 'closed']);
  });

  test('EOF cancels an outstanding grant immediately', () async {
    final received = Completer<void>();
    host.listen((request) => received.complete());
    input.add('pending-grant');
    await received.future;
    await input.close();
    expect(await result.timeout(const Duration(seconds: 2)), 0);
    expect(markers, ['ready', 'closed']);
  });

  test('a rejected grant cannot echo a credential or a host error', () async {
    host.listen((request) async {
      request.response
        ..statusCode = HttpStatus.forbidden
        ..write('private rejection details');
      await request.response.close();
    });
    input.add('untrusted-grant');
    expect(await next(), 'failed');
    expect(await result, 1);
    expect(markers, ['ready', 'failed']);
  });
}
