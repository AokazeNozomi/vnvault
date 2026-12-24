import 'dart:async';
import 'dart:io';

/// The Linux WebRTC runtime starts its audio device even for muted peers.
/// It aborts the process if the user's PulseAudio service cannot initialize.
/// Run the probe in a separate process before the first plugin call.
final class LinuxAudioProbe {
  Process? _process;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _process?.kill(ProcessSignal.sigkill);
  }

  Future<bool> available({
    Future<Process> Function()? launch,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (_cancelled) return false;
    try {
      final process =
          await (launch?.call() ??
              Process.start('/usr/bin/pactl', const ['info']));
      _process = process;
      // Never log output, which can contain the user and host names.
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      if (_cancelled) cancel();
      final result = await process.exitCode.timeout(
        timeout,
        onTimeout: () async {
          cancel();
          return process.exitCode;
        },
      );
      return !_cancelled && result == 0;
    } on ProcessException {
      return false;
    } finally {
      _process = null;
    }
  }
}
