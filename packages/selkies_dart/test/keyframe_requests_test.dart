import 'package:selkies_dart/src/keyframe_requests.dart';
import 'package:test/test.dart';

void main() {
  test('ongoing video loss retries twice quickly then backs off', () {
    final requests = KeyframeRequests();
    final times = [
      for (var ms = 0; ms < 3000; ms++)
        if (requests.take(ms, droppedDuringPlayback: true)) ms,
    ];
    expect(times, [0, 300, 600, 1600, 2600]);
    expect(requests.count, times.length);
  });

  test('cold start and repeated idle refreshes stay one second apart', () {
    final requests = KeyframeRequests();
    final times = [
      for (var ms = 0; ms < 3000; ms++)
        if (requests.take(ms, droppedDuringPlayback: false)) ms,
    ];
    expect(times, [0, 1000, 2000]);
  });

  test('heartbeats and recovery share the floor across accepted pictures', () {
    final requests = KeyframeRequests();
    expect(requests.take(0, droppedDuringPlayback: true), isTrue);
    expect(requests.take(300, droppedDuringPlayback: false), isFalse);
    expect(requests.take(320, droppedDuringPlayback: true), isTrue);
    expect(requests.take(620, droppedDuringPlayback: true), isTrue);
    expect(requests.take(920, droppedDuringPlayback: true), isFalse);
    requests.accepted();
    expect(requests.take(921, droppedDuringPlayback: true), isTrue);
    requests.accepted();
    expect(requests.take(922, droppedDuringPlayback: true), isFalse);
    expect(requests.take(1921, droppedDuringPlayback: false), isTrue);
    expect(requests.count, 5);
  });
}
