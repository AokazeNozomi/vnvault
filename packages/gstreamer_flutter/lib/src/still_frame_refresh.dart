import 'dart:async';

/// A hardware decoder may present the previous image when the final frame
/// arrives. Ask for one more frame after motion stops, even if decoding made
/// progress. A reply can itself leave a frame buffered.
final class StillFrameRefresh {
  StillFrameRefresh(this._probe);

  static const _quietMs = 500;
  final void Function() _probe;
  Timer? _check;
  int? _pressesAtRequest, _firstReplyMs, _lastAcceptedMs;
  int _lastPresses = 0;
  bool _afterPress = false, _retried = false;
  bool get afterPress => _afterPress;

  bool needed({
    required int accepted,
    required int decoded,
    required int? idleMs,
    bool early = false,
  }) =>
      _pressesAtRequest == null &&
      decoded > 0 &&
      accepted > decoded &&
      idleMs != null &&
      (early || idleMs >= _quietMs);

  void cancel() {
    _check?.cancel();
    _check = null;
  }

  /// Coalesce a rapid page advance at the shared keyframe deadline. A newer
  /// picture cancels this check, just like the initial probe.
  void retryAfter(Duration delay) {
    if (!_afterPress || _retried || _pressesAtRequest != null) return;
    _retried = true;
    cancel();
    _check = Timer(delay, _probe);
  }

  /// Call only when the session rate limiter actually sent a request.
  void requested(int presses) {
    cancel();
    _pressesAtRequest = presses;
    _firstReplyMs = null;
  }

  /// Observe accepted video only. Input or a timer alone cannot trigger
  /// another request. Treat even a late first response as part of the refresh.
  void accepted(int nowMs, {required int presses, required bool recovering}) {
    cancel();
    final previous = _lastAcceptedMs;
    final isolated = previous != null && nowMs - previous >= _quietMs;
    _afterPress = presses != _lastPresses && !recovering;
    _retried = false;
    _lastAcceptedMs = nowMs;
    _lastPresses = presses;
    if (_pressesAtRequest != null) {
      final reply = _firstReplyMs;
      final resumed = reply != null && (isolated || nowMs - reply >= 2000);
      if (!recovering && presses == _pressesAtRequest && !resumed) {
        _firstReplyMs ??= nowMs;
        return;
      }
      _pressesAtRequest = null;
    }
    // A lone page advance should not wait for the next 500 ms stats poll.
    // A second frame cancels this check during ordinary 30/60 fps playback.
    if (previous != null && !recovering && (isolated || _afterPress)) {
      _check = Timer(const Duration(milliseconds: 70), _probe);
    }
  }
}
