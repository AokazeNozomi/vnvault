import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gstreamer_flutter/src/web_rtc.dart';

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

  @override
  int videoWidth = 0;
  @override
  int videoHeight = 0;

  @override
  Future<void> setSrcObject({MediaStream? stream, String? trackId}) async {
    expect(trackId, '');
    attempts.add(stream!);
    await blocked?.future;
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
}
