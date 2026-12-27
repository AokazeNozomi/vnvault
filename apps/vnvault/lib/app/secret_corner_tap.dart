import 'package:flutter/gestures.dart';

/// Tracks rapid taps inside the top-left corner hitbox to toggle the iOS
/// private unlock form without rendering any visible control.
final class SecretCornerTap {
  static const _maxX = 104.0;
  static const _maxY = 108.0;
  static const _window = Duration(milliseconds: 550);
  static const _requiredTaps = 6;

  int _taps = 0;
  Duration _lastTap = Duration.zero;

  void reset() {
    _taps = 0;
  }

  bool record(PointerDownEvent event) {
    final outside = event.position.dx > _maxX || event.position.dy > _maxY;
    if (outside || event.timeStamp - _lastTap > _window) {
      _taps = 0;
    }
    if (outside) return false;
    _lastTap = event.timeStamp;
    if (++_taps < _requiredTaps) return false;
    _taps = 0;
    return true;
  }
}
