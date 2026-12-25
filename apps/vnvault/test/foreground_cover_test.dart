import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/core/foreground_cover.dart';

void main() {
  const codec = StandardMethodCodec();
  const channel = 'dev.vnvault/foreground';

  Future<bool> request(WidgetTester tester) {
    final response = Completer<bool>();
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel,
        codec.encodeMethodCall(const MethodCall('prepare')),
        (bytes) => response.complete(codec.decodeEnvelope(bytes!) as bool),
      ),
    );
    return response.future;
  }

  void rendered(WidgetTester tester, List<int> frames) {
    tester.platformDispatcher.onReportTimings!([
      for (final id in frames)
        FrameTiming(
          vsyncStart: 1,
          buildStart: 2,
          buildFinish: 3,
          rasterStart: 4,
          rasterFinish: 5,
          rasterFinishWallTime: 6,
          frameNumber: id,
        ),
    ]);
  }

  testWidgets('an older batch cannot reveal the previous surface', (
    tester,
  ) async {
    final private = ValueNotifier<bool>(true);
    addTearDown(private.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: private,
        builder: (_, unlocked, _) => Text(
          unlocked ? 'hidden' : 'standard',
          textDirection: TextDirection.ltr,
        ),
      ),
    );
    final cover = ForegroundCover(
      () => private.value = false,
      frameNumber: () => 18,
    );
    addTearDown(cover.dispose);
    bool? revealed;
    final result = request(tester).then((ready) => revealed = ready);
    expect(private.value, isFalse);
    expect(find.text('hidden'), findsOneWidget);
    rendered(tester, [13, 14]);
    await tester.pump();
    expect(find.text('standard'), findsOneWidget);
    rendered(tester, [15, 17]);
    await tester.idle();
    expect(revealed, isNull);
    rendered(tester, [16, 19]);
    await tester.idle();
    expect(await result, isTrue);
  });

  testWidgets('superseded requests, timeout and disposal keep the cover', (
    tester,
  ) async {
    var concealed = 0;
    var frame = 1;
    final cover = ForegroundCover(() => concealed++, frameNumber: () => frame);
    final old = request(tester);
    await tester.pump();
    final next = request(tester);
    frame++;
    await tester.pump();
    expect(await old, isFalse);
    rendered(tester, [1]);
    await tester.pump(const Duration(seconds: 6));
    expect(await next, isFalse);
    final retry = request(tester);
    await tester.pump();
    rendered(tester, [2]);
    await tester.idle();
    expect(await retry, isTrue);
    final last = request(tester);
    cover.dispose();
    await tester.pump();
    expect(await last, isFalse);
    expect(concealed, 4);
  });
}
