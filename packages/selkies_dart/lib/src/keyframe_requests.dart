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

  /// Return zero when granted or the remaining cooldown in milliseconds.
  /// Only lost video and a buffered picture after a press use recovery speed.
  int takeOrDelay(int nowMs, {required bool recovery}) {
    final fast = recovery && _attempts < 3;
    final remaining = _lastMs + (fast ? _recoveryMs : _normalMs) - nowMs;
    if (remaining > 0) return remaining;
    _lastMs = nowMs;
    _attempts++;
    _count++;
    return 0;
  }

  // A real frame ends recovery. Retain the last request time across bursts.
  void accepted() => _attempts = 0;
}
