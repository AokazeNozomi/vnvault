import 'package:selkies_dart/src/keyframe_requests.dart';
import 'package:test/test.dart';

void main() {
  test('ongoing video loss retries twice quickly then backs off', () {
    final requests = KeyframeRequests();
    final times = [
      for (var ms = 0; ms < 3000; ms++)
        if (requests.takeOrDelay(ms, recovery: true) == 0) ms,
    ];
    expect(times, [0, 300, 600, 1600, 2600]);
    expect(requests.count, times.length);
  });

  test('cold start and repeated idle refreshes stay one second apart', () {
    final requests = KeyframeRequests();
    final times = [
      for (var ms = 0; ms < 3000; ms++)
        if (requests.takeOrDelay(ms, recovery: false) == 0) ms,
    ];
    expect(times, [0, 1000, 2000]);
  });

  test('heartbeats and recovery share the floor across accepted pictures', () {
    final requests = KeyframeRequests();
    expect(requests.takeOrDelay(0, recovery: true), 0);
    expect(requests.takeOrDelay(300, recovery: false), 700);
    expect(requests.takeOrDelay(320, recovery: true), 0);
    expect(requests.takeOrDelay(620, recovery: true), 0);
    expect(requests.takeOrDelay(920, recovery: true), 700);
    requests.accepted();
    expect(requests.takeOrDelay(921, recovery: true), 0);
    requests.accepted();
    expect(requests.takeOrDelay(922, recovery: true), 299);
    expect(requests.takeOrDelay(1921, recovery: false), 0);
    expect(requests.count, 5);
  });
}
