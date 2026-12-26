import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer host;
  late Uri endpoint;
  final video = [4, 17, 0, 1, 0, 0, 5, 0, 3, 32, 0, 1, 1];
  setUp(() async {
    host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    endpoint = Uri.parse('ws://127.0.0.1:${host.port}/api/websockets');
  });
  tearDown(() => host.close(force: true));

  test('validateSelkiesEndpoint accepts wss and numeric loopback ws only', () {
    for (final valid in [
      'wss://example.org/api/websockets',
      'ws://127.0.0.1:8080/api/websockets',
      'ws://[::1]:8080/api/websockets',
    ]) {
      final uri = Uri.parse(valid);
      expect(validateSelkiesEndpoint(uri), same(uri));
    }
    for (final invalid in [
      'ws://localhost:8080/api/websockets',
      'ws://example.org/api/websockets',
      'ws://127.0.0.1.evil.example/api/websockets',
      'wss://user@example.org/api/websockets',
      'wss://example.org/api/websockets?token=secret',
      'wss://example.org/api/websockets#fragment',
      'wss:///api/websockets',
      'https://example.org/api/websockets',
    ]) {
      expect(
        () => validateSelkiesEndpoint(Uri.parse(invalid)),
        throwsFormatException,
        reason: invalid,
      );
    }
  });

  test(
    'rejects unsafe URLs and invalid credentials before connecting',
    () async {
      for (final url in [
        'ws://example.org',
        'ws://localhost:8080/api/websockets',
        'ws://127.0.0.1.evil.example',
        'wss://user@localhost',
        'wss://localhost/?token=example',
        'wss://localhost/#frag',
        'https://example.org',
      ]) {
        await expectLater(
          SelkiesSession.connect(Uri.parse(url), accept: (_) => true),
          throwsFormatException,
        );
      }
      for (final badAuth in const <SelkiesAuth>[
        SelkiesTokenAuth(''),
        SelkiesBasicAuth(username: 'u:x', password: 'p'),
        SelkiesBasicAuth(username: 'u', password: ''),
        SelkiesBasicAuth(username: '', password: 'p'),
      ]) {
        await expectLater(
          SelkiesSession.connect(endpoint, auth: badAuth, accept: (_) => true),
          throwsFormatException,
        );
      }
    },
  );

  test('a redirect cannot forward a token or password', () async {
    var attempts = 0;
    host.listen((request) async {
      attempts++;
      await request.response.redirect(
        Uri.parse('http://127.0.0.1:${host.port}/redirect'),
      );
    });
    await expectLater(
      SelkiesSession.connect(
        endpoint,
        auth: const SelkiesTokenAuth('demo'),
        accept: (_) => true,
      ),
      throwsA(isA<WebSocketException>()),
    );
    expect(attempts, 1);
  });

  test(
    'Basic controller sends settings, acknowledges frames and releases input',
    () async {
      final received = <String>[];
      final drained = Completer<void>();
      host.listen((request) async {
        expect(request.headers.value('authorization'), 'Basic dTpw');
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic msg) {
          received.add(msg as String);
          if (msg == 'kr') drained.complete();
        });
        peer.add('MODE websockets');
        peer.add(video);
      });
      final first = Completer<void>();
      final session = await SelkiesSession.connect(
        endpoint,
        auth: const SelkiesBasicAuth(username: 'u', password: 'p'),
        audio: false,
        accept: (p) {
          first.complete();
          return true;
        },
      );
      addTearDown(session.close);
      await first.future;
      expect(session.controls.hasInput, isTrue);
      session.controls.key(32, down: true);
      session.controls.pointer(1300, -5, 1);
      session.controls.releaseInput();
      await drained.future;
      expect(
        received,
        containsAllInOrder([
          '_frag,1',
          startsWith('SETTINGS,'),
          'STOP_AUDIO',
          startsWith('CLIENT_FRAME_ACK 1 '),
          'kd,32',
          'm,1279,0,1,0',
          'm,1279,0,0,0',
          'kr',
        ]),
      );
      final json = jsonDecode(received[1].substring(9)) as Map<String, dynamic>;
      expect(json['encoder'], 'h264enc');
      expect(json['framerate'], 30);
      session.close();
      session.close();
      expect(session.controls.hasInput, isFalse);
      expect(await session.done, 'Disconnected');
    },
  );

  test(
    'a voice pause keeps playback alive and delivers the tail once',
    () async {
      host.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic _) {});
        peer
          ..add(video)
          ..add([1, 0x80])
          ..add([1, 0x80, 0xfc, 0xff, 0xfe])
          ..add([4, 16, 0, 2, ...video.skip(4)]);
      });
      final secondFrame = Completer<String>();
      final tails = <OpusPacket>[];
      final session = await SelkiesSession.connect(
        endpoint,
        accept: (packet) {
          if (packet is OpusPacket) tails.add(packet);
          if (packet is H264Frame && packet.id == 2) {
            secondFrame.complete('video');
          }
          return true;
        },
      );
      addTearDown(session.close);
      expect(await Future.any([session.done, secondFrame.future]), 'video');
      expect(session.acceptedFrames, 2);
      expect(session.audioPackets, 1);
      expect(session.droppedPackets, 0);
      expect(tails.single.quiet, isTrue);
      expect(tails.single.bytes, [0xfc, 0xff, 0xfe]);
    },
  );

  test('video gaps count completed frames separately from idle time', () async {
    final connected = Completer<WebSocket>();
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.listen((dynamic _) {});
      connected.complete(peer);
    });
    late Completer<void> delivered;
    final session = await SelkiesSession.connect(
      endpoint,
      accept: (_) {
        delivered.complete();
        return true;
      },
    );
    addTearDown(session.close);
    final peer = await connected.future;
    Future<void> send(List<Object> messages) async {
      delivered = Completer<void>();
      for (final message in messages) {
        peer.add(message);
      }
      await delivered.future;
    }

    expect(session.videoIdleMs, isNull);
    await send([video]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final idle = session.videoIdleMs!;
    expect(idle, greaterThan(0));
    // Neither an incomplete fragment nor a delivered Opus packet ends a gap.
    await send([
      [9, 2, ...video.take(5)],
      [1, 0, 3],
    ]);
    expect(session.maxVideoGapMs, isNull);
    expect(session.videoIdleMs, greaterThanOrEqualTo(idle));
    await send([
      [9, 1, ...video.skip(5)],
    ]);
    final gap = session.maxVideoGapMs;
    expect(gap, greaterThanOrEqualTo(idle));

    await send([
      'PIPELINE_RESETTING primary',
      [1, 0, 3],
    ]);
    expect(session.videoIdleMs, isNull);
    await send([video]);
    expect(session.maxVideoGapMs, gap);
    session.close();
    expect(session.videoIdleMs, isNull);
  });

  test('60 fps preserves the WebSocket codec and display options', () async {
    final settings = Completer<String>();
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.listen((dynamic msg) {
        if (msg is String && msg.startsWith('SETTINGS,')) {
          settings.complete(msg);
        }
      });
    });
    final session = await SelkiesSession.connect(
      endpoint,
      frameRate: SelkiesFrameRate.fps60,
      accept: (_) => true,
    );
    addTearDown(session.close);
    expect(jsonDecode((await settings.future).substring(9)), {
      'displayId': 'primary',
      'initialClientWidth': 1280,
      'initialClientHeight': 800,
      'framerate': 60,
      'encoder': 'h264enc',
      'video_fullcolor': false,
      'video_10bit': false,
      'audioRedundancy': false,
    });
  });

  test('WebRTC leaves codec and resolution negotiation to the peer', () {
    for (final rate in SelkiesFrameRate.values) {
      final message = selkiesVideoSettings(webRtc: true, frameRate: rate);
      expect(message, startsWith('SETTINGS,'));
      expect(jsonDecode(message.substring(9)), {
        'displayId': 'primary',
        'framerate': rate.fps,
      });
    }
  });

  test(
    'secure sessions honor grants, recover at keyframes and interleave Opus',
    () async {
      final received = <String>[];
      final ready = Completer<void>();
      host.listen((request) async {
        expect(request.uri.query, isEmpty);
        final peer = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (offers) {
            expect(offers, contains('selkies.token.ZGVtbw'));
            return 'selkies';
          },
        );
        peer.listen((dynamic msg) {
          received.add(msg as String);
          if (msg == 'kd,65') {
            peer.add('MK_ACCESS,0');
            peer.add([1, 0, 4]);
          }
        });
        peer.add('MODE websockets');
        peer.add(video);
        peer.add([4, 16, ...video.skip(2)]);
        peer.add([1, 0, 3]);
        peer.add('MK_ACCESS,1');
        peer.add(video);
      });
      var videoCalls = 0;
      final access = <bool>[];
      late SelkiesSession session;
      session = await SelkiesSession.connect(
        endpoint,
        auth: const SelkiesTokenAuth('demo'),
        accept: (packet) {
          access.add(session.controls.hasInput);
          session.controls.key(65, down: true);
          if (packet is H264Frame) return ++videoCalls > 1;
          if (packet.bytes.first == 4) ready.complete();
          return true;
        },
      );
      addTearDown(session.close);
      await ready.future;
      expect(access, [false, false, true, false]);
      expect(received.where((m) => m == 'kd,65'), hasLength(1));
      expect(received, contains('REQUEST_KEYFRAME'));
      expect(session.acceptedFrames, 1);
      expect(session.droppedPackets, 2);
      expect(session.droppedVideoFrames, 2);
      expect(session.rejectedVideoFrames, 1);
      expect(session.skippedDeltaFrames, 1);
      expect(session.droppedAudioPackets, 0);
      expect(session.waitingForKeyframe, isFalse);
      expect(session.audioPackets, 2);
    },
  );

  test(
    'reset skips deltas, requests a keyframe and respects revoked input',
    () async {
      final received = <String>[];
      final ready = Completer<void>();
      host.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic msg) {
          received.add(msg as String);
          if (msg == 'kd,65') {
            peer
              ..add('MK_ACCESS,0')
              ..add('MODE websockets')
              ..add('PIPELINE_RESETTING primary')
              ..add([4, 16, ...video.skip(2)])
              ..add([1, 0, 3]);
          } else if (msg == 'REQUEST_KEYFRAME') {
            peer.add(video);
          }
        });
        peer
          ..add('MODE websockets')
          ..add(video);
      });
      final first = Completer<void>();
      final session = await SelkiesSession.connect(
        endpoint,
        accept: (packet) {
          if (packet is! H264Frame) return false;
          if (first.isCompleted) {
            ready.complete();
          } else {
            first.complete();
          }
          return true;
        },
      );
      addTearDown(session.close);
      await first.future;
      session.controls.key(65, down: true);
      await ready.future;
      expect(received, containsAllInOrder(['kd,65', 'kr', 'REQUEST_KEYFRAME']));
      expect(session.controls.hasInput, isFalse);
      expect(session.acceptedFrames, 2);
      expect(session.droppedVideoFrames, 1);
      expect(session.rejectedVideoFrames, 0);
      expect(session.skippedDeltaFrames, 1);
      expect(session.droppedAudioPackets, 1);
      expect(session.waitingForKeyframe, isFalse);
      expect(session.keyframeRequests, 1);
    },
  );

  test('a stalled first picture has its own deadline', () async {
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.listen((dynamic _) {});
      peer.add('MODE websockets');
    });
    final session = await SelkiesSession.connect(
      endpoint,
      startupTimeout: const Duration(milliseconds: 250),
      accept: (_) => true,
    );
    addTearDown(session.close);
    expect(
      await session.done.timeout(const Duration(seconds: 3)),
      'Timed out waiting for H.264 video',
    );
    expect(session.acceptedFrames, 0);
    expect(session.controls.hasInput, isFalse);
  });

  test('cold startup can take longer than recovery', () async {
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.listen((dynamic _) {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      peer.add(video);
    });
    final ready = Completer<void>();
    final session = await SelkiesSession.connect(
      endpoint,
      keyframeTimeout: const Duration(milliseconds: 10),
      accept: (_) {
        ready.complete();
        return true;
      },
    );
    addTearDown(session.close);
    await ready.future.timeout(const Duration(seconds: 3));
    expect(session.acceptedFrames, 1);
    expect(session.waitingForKeyframe, isFalse);
  });

  test(
    'a missed refresh drops dependent pictures until the next keyframe',
    () async {
      Timer? sending;
      addTearDown(() => sending?.cancel());
      final recovered = Completer<void>();
      final delivered = <int>[];
      var requests = 0;
      host.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic message) {
          if (message != 'REQUEST_KEYFRAME') return;
          if (++requests == 1) {
            // The host keeps sending deltas instead of the requested picture.
            sending = Timer.periodic(const Duration(milliseconds: 20), (_) {
              peer.add([4, 16, 0, 3, ...video.skip(4)]);
            });
          } else {
            sending?.cancel();
            peer.add([4, 17, 0, 4, ...video.skip(4)]);
          }
        });
        peer
          ..add(video)
          ..add([4, 16, 0, 2, ...video.skip(4)]);
      });
      final session = await SelkiesSession.connect(
        endpoint,
        accept: (packet) {
          final id = (packet as H264Frame).id;
          delivered.add(id);
          if (id == 4) recovered.complete();
          return id != 2;
        },
      );
      addTearDown(session.close);
      await recovered.future.timeout(const Duration(seconds: 5));
      expect(delivered, [1, 2, 4]);
      expect(session.waitingForKeyframe, isFalse);
      expect(session.keyframeRequests, 2);
      expect(session.acceptedFrames, 2);
      expect(session.droppedVideoFrames, greaterThan(1));
      expect(session.rejectedVideoFrames, 1);
      expect(session.skippedDeltaFrames, session.droppedVideoFrames - 1);
    },
  );

  test(
    'a failed recovery after good video cannot leave a frozen session',
    () async {
      host.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic _) {});
        peer
          ..add('MODE websockets')
          ..add(video)
          ..add([4, 16, ...video.skip(2)])
          ..add([4, 16, ...video.skip(2)]);
      });
      final session = await SelkiesSession.connect(
        endpoint,
        keyframeTimeout: const Duration(milliseconds: 500),
        accept: (packet) => packet is H264Frame && packet.keyFrame,
      );
      addTearDown(session.close);
      expect(
        await session.done.timeout(const Duration(seconds: 3)),
        'Timed out waiting for H.264 video',
      );
      expect(session.keyframeRequests, 1);
      expect(session.acceptedFrames, 1);
      expect(session.droppedVideoFrames, 2);
      expect(session.controls.hasInput, isFalse);
    },
  );

  test(
    'a decoder refresh requests a new still frame without flooding the host',
    () async {
      final received = <String>[];
      final first = Completer<void>();
      final fresh = Completer<void>();
      host.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((dynamic msg) {
          if (msg == 'REQUEST_KEYFRAME') {
            received.add(msg as String);
            peer.add(video);
          }
        });
        peer.add(video);
      });
      final session = await SelkiesSession.connect(
        endpoint,
        accept: (_) {
          if (!first.isCompleted) {
            first.complete();
          } else if (!fresh.isCompleted) {
            fresh.complete();
          }
          return true;
        },
      );
      addTearDown(session.close);
      await first.future;
      session
        ..requestKeyframe()
        ..requestKeyframe();
      await fresh.future;
      expect(session.acceptedFrames, 2);
      expect(session.waitingForKeyframe, isFalse);
      session
        ..close()
        ..requestKeyframe();
      expect(session.keyframeRequests, 1);
      expect(received, ['REQUEST_KEYFRAME']);
    },
  );

  test('only a fresh press can use the shorter buffered-frame delay', () async {
    final first = Completer<void>();
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.listen((dynamic _) {});
      peer
        ..add('MODE websockets')
        ..add(video);
    });
    final session = await SelkiesSession.connect(
      endpoint,
      accept: (_) {
        first.complete();
        return true;
      },
    );
    addTearDown(session.close);
    await first.future;
    expect(session.requestKeyframe(), isNull);
    final idle = session.requestKeyframe(afterPress: true)!;
    session.controls.key(32, down: true);
    final pressed = session.requestKeyframe(afterPress: true)!;
    expect(
      idle - pressed,
      greaterThanOrEqualTo(const Duration(milliseconds: 700)),
    );
    expect(pressed, lessThanOrEqualTo(const Duration(milliseconds: 300)));
    expect(session.keyframeRequests, 1);
    await Future<void>.delayed(pressed + const Duration(milliseconds: 30));
    expect(session.requestKeyframe(afterPress: true), isNull);
    session.controls.key(32, down: true);
    final repeat = session.requestKeyframe(afterPress: true)!;
    expect(repeat, greaterThan(pressed));
    expect(session.keyframeRequests, 2);
  });

  test('malformed media closes and discards private host text', () async {
    host.listen((request) async {
      final peer = await WebSocketTransformer.upgrade(request);
      peer.add([4, 1]);
    });
    final session = await SelkiesSession.connect(endpoint, accept: (_) => true);
    expect(await session.done, 'Invalid media or unsupported codec');
  });

  test(
    'closing socket during frame ACK never raises uncaught errors',
    () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final peerReady = Completer<WebSocket>();
        host.listen((request) async {
          final peer = await WebSocketTransformer.upgrade(request);
          peer.listen((dynamic _) {});
          peerReady.complete(peer);
        });
        late SelkiesSession session;
        final gotFrame = Completer<void>();
        session = await SelkiesSession.connect(
          endpoint,
          accept: (_) {
            session.close();
            gotFrame.complete();
            return true;
          },
        );
        final peer = await peerReady.future;
        peer.add(video);
        await gotFrame.future;
        await peer.close();
        await Future<void>.delayed(const Duration(milliseconds: 320));
        expect(await session.done, 'Disconnected');
      }, (error, _) => errors.add(error));
      expect(errors, isEmpty);
    },
  );
}
