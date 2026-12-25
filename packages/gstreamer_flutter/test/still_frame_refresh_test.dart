import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/src/still_frame_refresh.dart';

void main() {
  late StillFrameRefresh refresh;
  var probes = 0;
  setUp(() {
    probes = 0;
    refresh = StillFrameRefresh(() => probes++);
  });
  tearDown(() => refresh.cancel());

  bool needed({int accepted = 9, int decoded = 8, int? idleMs = 500}) =>
      refresh.needed(accepted: accepted, decoded: decoded, idleMs: idleMs);

  void frame(int at, {int presses = 0, bool recovering = false}) =>
      refresh.accepted(at, presses: presses, recovering: recovering);

  testWidgets('probe once after a lone page and cancel on close', (
    tester,
  ) async {
    frame(0);
    frame(800);
    await tester.pump(const Duration(milliseconds: 69));
    expect(probes, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(probes, 1);
    expect(
      refresh.needed(accepted: 2, decoded: 1, idleMs: 70, early: true),
      isTrue,
    );
    frame(900, presses: 1);
    refresh.cancel();
    await tester.pump(const Duration(seconds: 3));
    expect(probes, 1);
  });

  for (final interval in [16, 33]) {
    testWidgets('streaming every $interval ms cancels probes', (tester) async {
      frame(0);
      for (var i = 0; i < 64; i++) {
        frame(1000 + i * interval, presses: i >= 30 ? 1 : 0);
        await tester.pump(Duration(milliseconds: interval));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(probes, 0);
    });
  }

  testWidgets('a picture already in flight does not hide the new page', (
    tester,
  ) async {
    frame(0);
    frame(600, presses: 1);
    await tester.pump(const Duration(milliseconds: 22));
    frame(622, presses: 1);
    await tester.pump(const Duration(milliseconds: 69));
    expect(probes, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(probes, 1);
    expect(refresh.afterPress, isTrue);
    expect(
      refresh.needed(accepted: 3, decoded: 2, idleMs: 70, early: true),
      isTrue,
    );
    expect(
      refresh.needed(accepted: 3, decoded: 3, idleMs: 70, early: true),
      isFalse,
    );
    refresh.requested(1);
    frame(702, presses: 1);
    frame(724, presses: 1);
    await tester.pump(const Duration(seconds: 3));
    expect(probes, 1);
  });

  testWidgets('decoder recovery ends a pending page check', (tester) async {
    frame(0);
    frame(100, presses: 1);
    frame(110, presses: 1, recovering: true);
    frame(130, presses: 1);
    await tester.pump(const Duration(milliseconds: 300));
    expect(refresh.afterPress, isFalse);
    expect(probes, 0);
  });

  test('one buffered picture after progress can hide a dialogue change', () {
    expect(needed(decoded: 0), isFalse);
    expect(needed(decoded: 9), isFalse);
    expect(needed(idleMs: null), isFalse);
    expect(needed(idleMs: 499), isFalse);
    expect(needed(), isTrue);
    // Being rate limited does not consume the one opportunity to refresh.
    expect(needed(idleMs: 1000), isTrue);
    refresh.requested(0);
    expect(needed(idleMs: 60000), isFalse);
  });

  testWidgets('a blocked press coalesces once and newer video cancels it', (
    tester,
  ) async {
    frame(0);
    frame(100, presses: 1);
    await tester.pump(const Duration(milliseconds: 70));
    expect(probes, 1);
    refresh.retryAfter(const Duration(milliseconds: 130));
    frame(200, presses: 2);
    await tester.pump(const Duration(milliseconds: 70));
    expect(probes, 2);
    refresh.retryAfter(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 29));
    expect(probes, 2);
    await tester.pump(const Duration(milliseconds: 1));
    expect(probes, 3);
    refresh.retryAfter(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(probes, 3);
  });

  test('a late reply and its burst never request their own refresh', () {
    refresh.requested(0);
    for (final time in [5000, 5050, 5150, 5200]) {
      frame(time);
      expect(needed(idleMs: 3000), isFalse);
    }
    frame(6000);
    expect(needed(), isTrue);
  });

  test('a press followed by one frame can supersede a missing reply', () {
    refresh.requested(0);
    frame(10000, presses: 1);
    expect(needed(), isTrue);
    refresh.requested(1);
    frame(15000, presses: 1);
    expect(needed(), isFalse);
    frame(15020, presses: 2);
    expect(needed(), isTrue);
  });

  test('recovery and sustained playback can each start a new still', () {
    refresh.requested(0);
    frame(100, recovering: true);
    expect(needed(), isTrue);
    refresh.requested(0);
    for (var t = 200; t < 2200; t += 40) {
      frame(t);
      expect(needed(idleMs: 40), isFalse);
    }
    frame(2200);
    expect(needed(), isTrue);
  });
}
