/// Limits refresh requests from the decoder, the heartbeat and frame loss.
/// Times come from the same connection-local monotonic clock.
final class KeyframeRequests {
  static const _normalMs = 1000;
  // Selkies 2.3.1 accepts one request per display per 250 ms. Leave room
  // for jitter, then back off if the sender cannot produce a useful frame.
  static const _recoveryMs = 300;
  int _lastMs = -_normalMs;
  int _attempts = 0;
  int _count = 0;

  int get count => _count;

  /// Only use the faster interval while receiving unusable frames after
  /// playback began. A cold host or an idle screen keeps its normal cadence.
  bool take(int nowMs, {required bool droppedDuringPlayback}) {
    final fast = droppedDuringPlayback && _attempts < 3;
    if (nowMs - _lastMs < (fast ? _recoveryMs : _normalMs)) return false;
    _lastMs = nowMs;
    _attempts++;
    _count++;
    return true;
  }

  // A real frame ends recovery. Retain the last request time across bursts.
  void accepted() => _attempts = 0;
}
