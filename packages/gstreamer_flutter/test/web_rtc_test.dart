import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gstreamer_flutter/src/desktop_video_binding.dart';
import 'package:gstreamer_flutter/src/webrtc_stream.dart';
import 'package:selkies_dart/selkies_dart.dart';

final class _Video extends Fake implements MediaStream {
  _Video(this.id, [this.ownerTag = 'peer']);
  @override
  final String id;
  @override
  final String ownerTag;
}

final class _Renderer extends Fake implements RTCVideoRenderer {
  final attempts = <MediaStream>[];
  Completer<void>? blocked;
  Completer<void>? initEntered;
  Completer<void>? initGate;
  int initializeCalls = 0;
  int disposeCalls = 0;

  @override
  int videoWidth = 0;
  @override
  int videoHeight = 0;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (initEntered case final entered? when !entered.isCompleted) {
      entered.complete();
    }
    await initGate?.future;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }

  @override
  Future<void> setSrcObject({MediaStream? stream, String? trackId}) async {
    expect(trackId, '');
    attempts.add(stream!);
    await blocked?.future;
  }
}

final class _Peer extends Fake implements RTCPeerConnection {
  Completer<RTCSessionDescription>? answerGate;
  Completer<void>? answerEntered;
  Completer<void>? localDescGate;
  Completer<void>? localDescEntered;
  Completer<void>? candidateGate;
  Completer<void>? candidateEntered;
  bool setLocalCalled = false;
  int candidatesAdded = 0;
  bool disposed = false;

  @override
  void Function(RTCPeerConnectionState)? onConnectionState;
  @override
  void Function(RTCIceCandidate)? onIceCandidate;
  @override
  void Function(MediaStream)? onAddStream;
  @override
  void Function(RTCTrackEvent)? onTrack;
  @override
  void Function(RTCDataChannel)? onDataChannel;

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {}

  @override
  Future<RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async {
    if (answerEntered case final entered? when !entered.isCompleted) {
      entered.complete();
    }
    if (answerGate != null) return answerGate!.future;
    return RTCSessionDescription('v=0', 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    setLocalCalled = true;
    if (localDescEntered case final entered? when !entered.isCompleted) {
      entered.complete();
    }
    await localDescGate?.future;
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    candidatesAdded++;
    if (candidateEntered case final entered? when !entered.isCompleted) {
      entered.complete();
    }
    await candidateGate?.future;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  late _Renderer renderer;
  late DesktopVideoBinding binding;
  late int failures;
  setUp(() {
    failures = 0;
    renderer = _Renderer();
    binding = DesktopVideoBinding(renderer, () => failures++);
  });
  tearDown(() => binding.close());

  test('registration retries only the active peer and only once', () async {
    final video = _Video('main');
    binding.track(video);
    await pumpEventQueue();
    binding
      ..registered(_Video('main', 'stale-peer'))
      ..registered(_Video('other'));
    await pumpEventQueue();
    expect(renderer.attempts, [video]);
    binding
      ..registered(_Video('main'))
      ..registered(_Video('main'));
    await pumpEventQueue();
    expect(renderer.attempts, [video, video]);
    expect(failures, 0);
  });

  test('a visible video and superseded track need no retry', () async {
    final current = _Video('current');
    binding
      ..track(_Video('old'))
      ..registered(_Video('old'))
      ..track(current);
    await pumpEventQueue();
    renderer
      ..videoWidth = 1280
      ..videoHeight = 800;
    binding.registered(current);
    await pumpEventQueue();
    expect(renderer.attempts, [current]);
  });

  test('lock drains a pending bind and suppresses all later binds', () async {
    final active = _Video('main');
    final blocked = renderer.blocked = Completer<void>();
    binding.track(active);
    await pumpEventQueue();
    binding.registered(active);
    var closed = false;
    final closing = binding.close().then((_) => closed = true);
    binding
      ..track(_Video('late'))
      ..registered(active);
    await pumpEventQueue();
    expect(closed, isFalse);
    blocked.completeError(StateError('closed while attaching'));
    await closing;
    expect(renderer.attempts, [active]);
    expect(failures, 0);
  });

  test('a live native binding failure is reported', () async {
    final blocked = renderer.blocked = Completer<void>();
    binding.track(_Video('main'));
    await pumpEventQueue();
    blocked.completeError(StateError('native binding failed'));
    await pumpEventQueue();
    expect(failures, 1);
  });

  group('RtcStream close mid-negotiation', () {
    Future<({RtcStream rtc, _Peer peer, List<String> sent, HttpServer server})>
    openWithPeer(_Peer peer) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sent = <String>[];
      final socketReady = Completer<WebSocket>();
      final sessionReady = Completer<void>();
      unawaited(
        server.first.then((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socketReady.complete(socket);
          socket.listen((data) {
            if (data is String) {
              sent.add(data);
              if (data.startsWith('HELLO client ')) {
                socket.add('HELLO');
              } else if (data == 'SESSION server') {
                socket.add('SESSION_OK peer1');
                sessionReady.complete();
              }
            }
          });
        }),
      );
      final rtc = RtcStream(
        frameRate: SelkiesFrameRate.fps30,
        renderer: _Renderer(),
        createPeer: (_) async => peer,
        checkAudio: () async => true,
      );
      await rtc.open(
        Uri.parse('ws://127.0.0.1:${server.port}/api/webrtc/signaling/'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      final socket = await socketReady.future;
      await sessionReady.future;
      socket.add(
        'peer1 ${jsonEncode({
          'ice': {'candidate': 'a=1', 'sdpMid': '0', 'sdpMLineIndex': 0},
        })}',
      );
      socket.add(
        'peer1 ${jsonEncode({
          'ice': {'candidate': 'a=2', 'sdpMid': '0', 'sdpMLineIndex': 0},
        })}',
      );
      socket.add(
        'peer1 ${jsonEncode({
          'sdp': {'type': 'offer', 'sdp': 'v=0'},
        })}',
      );
      return (rtc: rtc, peer: peer, sent: sent, server: server);
    }

    test('awaits createAnswer and skips setLocalDescription/send', () async {
      final peer = _Peer()
        ..answerGate = Completer<RTCSessionDescription>()
        ..answerEntered = Completer<void>();
      final fixture = await openWithPeer(peer);
      addTearDown(() => fixture.server.close(force: true));
      await peer.answerEntered!.future.timeout(const Duration(seconds: 5));
      final closing = fixture.rtc.close();
      await pumpEventQueue();
      expect(peer.disposed, isFalse);
      peer.answerGate!.complete(RTCSessionDescription('v=0', 'answer'));
      await closing;
      expect(peer.disposed, isTrue);
      expect(peer.setLocalCalled, isFalse);
      expect(peer.candidatesAdded, 0);
      expect(fixture.sent.where((m) => m.contains('"sdp"')), isEmpty);
    });

    test('awaits setLocalDescription and skips send/candidates', () async {
      final peer = _Peer()
        ..localDescGate = Completer<void>()
        ..localDescEntered = Completer<void>();
      final fixture = await openWithPeer(peer);
      addTearDown(() => fixture.server.close(force: true));
      await peer.localDescEntered!.future.timeout(const Duration(seconds: 5));
      final closing = fixture.rtc.close();
      await pumpEventQueue();
      expect(peer.disposed, isFalse);
      peer.localDescGate!.complete();
      await closing;
      expect(peer.disposed, isTrue);
      expect(peer.candidatesAdded, 0);
      expect(fixture.sent.where((m) => m.contains('"sdp"')), isEmpty);
    });

    test('awaits in-flight addCandidate and skips remaining', () async {
      final peer = _Peer()
        ..candidateGate = Completer<void>()
        ..candidateEntered = Completer<void>();
      final fixture = await openWithPeer(peer);
      addTearDown(() => fixture.server.close(force: true));
      await peer.candidateEntered!.future.timeout(const Duration(seconds: 5));
      final closing = fixture.rtc.close();
      await pumpEventQueue();
      expect(peer.disposed, isFalse);
      expect(peer.candidatesAdded, 1);
      peer.candidateGate!.complete();
      await closing;
      expect(peer.disposed, isTrue);
      expect(peer.candidatesAdded, 1);
    });
  });

  group('RtcStream open/close lifecycle', () {
    test('close during renderer initialize awaits init and disposes renderer', () async {
      final renderer = _Renderer()
        ..initEntered = Completer<void>()
        ..initGate = Completer<void>();
      var createPeerCalled = false;
      final rtc = RtcStream(
        frameRate: SelkiesFrameRate.fps30,
        renderer: renderer,
        createPeer: (_) async {
          createPeerCalled = true;
          return _Peer();
        },
        checkAudio: () async => true,
      );

      final opening = rtc.open(
        Uri.parse('ws://127.0.0.1:1/api/webrtc/signaling/'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      await renderer.initEntered!.future;

      var closeDone = false;
      final closing1 = rtc.close().then((_) => closeDone = true);
      final closing2 = rtc.close();
      expect(closeDone, isFalse);
      expect(renderer.disposeCalls, 0);

      renderer.initGate!.complete();
      await Future.wait([opening, closing1, closing2]);

      expect(createPeerCalled, isFalse);
      expect(renderer.initializeCalls, 1);
      expect(renderer.disposeCalls, 1);
      expect(await rtc.done, 'Disconnected');
    });

    test('close during createPeer awaits creation and disposes peer and renderer', () async {
      final renderer = _Renderer();
      final peer = _Peer();
      final createEntered = Completer<void>();
      final createGate = Completer<RTCPeerConnection>();
      final rtc = RtcStream(
        frameRate: SelkiesFrameRate.fps30,
        renderer: renderer,
        createPeer: (_) {
          createEntered.complete();
          return createGate.future;
        },
        checkAudio: () async => true,
      );

      final opening = rtc.open(
        Uri.parse('ws://127.0.0.1:1/api/webrtc/signaling/'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      await createEntered.future;

      var closeDone = false;
      final closing = rtc.close().then((_) => closeDone = true);
      expect(closeDone, isFalse);
      expect(peer.disposed, isFalse);
      expect(renderer.disposeCalls, 0);

      createGate.complete(peer);
      await Future.wait([opening, closing]);

      expect(peer.disposed, isTrue);
      expect(renderer.disposeCalls, 1);
      expect(await rtc.done, 'Disconnected');
    });

    test('open failure after renderer init cleans up and rethrows', () async {
      final renderer = _Renderer();
      final rtc = RtcStream(
        frameRate: SelkiesFrameRate.fps30,
        renderer: renderer,
        createPeer: (_) async => throw StateError('peer boom'),
        checkAudio: () async => true,
      );

      await expectLater(
        rtc.open(
          Uri.parse('ws://127.0.0.1:1/api/webrtc/signaling/'),
          attempt: SelkiesConnectionAttempt(),
          auth: const SelkiesAnonymousAuth(),
          audio: false,
        ),
        throwsStateError,
      );

      expect(renderer.initializeCalls, 1);
      expect(renderer.disposeCalls, 1);
      expect(await rtc.done, 'Disconnected');
    });

    test('concurrent close during failing createPeer does not deadlock', () async {
      final renderer = _Renderer();
      final createEntered = Completer<void>();
      final createGate = Completer<RTCPeerConnection>();
      final rtc = RtcStream(
        frameRate: SelkiesFrameRate.fps30,
        renderer: renderer,
        createPeer: (_) {
          createEntered.complete();
          return createGate.future;
        },
        checkAudio: () async => true,
      );

      final opening = rtc.open(
        Uri.parse('ws://127.0.0.1:1/api/webrtc/signaling/'),
        attempt: SelkiesConnectionAttempt(),
        auth: const SelkiesAnonymousAuth(),
        audio: false,
      );
      await createEntered.future;

      final closing = rtc.close();
      createGate.completeError(StateError('peer boom'));

      await expectLater(opening, throwsStateError);
      await closing;

      expect(renderer.disposeCalls, 1);
      expect(await rtc.done, 'Disconnected');
    });
  });
}
