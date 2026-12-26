import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/src/linux_audio_probe.dart';

final class _Probe extends Fake implements Process {
  final stopped = Completer<int>();
  ProcessSignal? signal;

  @override
  Future<int> get exitCode => stopped.future;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    this.signal = signal;
    stopped.complete(-9);
    return true;
  }
}

void main() {
  test('only a working PulseAudio server allows Linux WebRTC', () async {
    for (final status in [0, 1]) {
      final process = _Probe()..stopped.complete(status);
      final available = await LinuxAudioProbe().available(
        launch: () async => process,
      );
      expect(available, status == 0);
      expect(process.signal, isNull);
    }
    expect(
      await LinuxAudioProbe().available(
        launch: () async => throw const ProcessException('pactl', ['info']),
      ),
      isFalse,
    );
  });

  test('an unresponsive PulseAudio service is bounded and reaped', () async {
    final process = _Probe();
    final available = await LinuxAudioProbe().available(
      launch: () async => process,
      timeout: const Duration(milliseconds: 1),
    );
    expect(available, isFalse);
    expect(process.signal, ProcessSignal.sigkill);
    expect(process.stopped.isCompleted, isTrue);
  });

  test('locking during process creation prevents initialization', () async {
    final probe = LinuxAudioProbe();
    final process = _Probe();
    final pending = probe.available(launch: () async => process);
    probe.cancel();
    expect(await pending, isFalse);
    expect(process.signal, ProcessSignal.sigkill);
    expect(
      await probe.available(launch: () => fail('already closed')),
      isFalse,
    );
  });
}
