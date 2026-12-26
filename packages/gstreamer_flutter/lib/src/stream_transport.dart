import 'package:flutter/widgets.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'playback_sample.dart';

/// Unified playback transport consumed by SelkiesPlayer.
abstract interface class StreamTransport {
  SelkiesControls get controls;
  bool get isReady;
  Widget get video;
  Future<String> get done;

  Future<void> open(
    Uri endpoint, {
    required SelkiesConnectionAttempt attempt,
    required SelkiesAuth auth,
    required bool audio,
  });

  /// Polls transport statistics and checks playback health.
  /// Completes [done] on health check failure instead of throwing.
  Future<({String? status, PlaybackSample? sample})> poll({
    required int elapsedMs,
    required bool includeDiagnostics,
    required String Function(int bytes) formatRate,
  });

  Future<void> close();
}
