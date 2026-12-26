import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keep the native iOS cover over the old view until the engine reports a
/// rasterized frame from after concealment. Timings can arrive in batches
/// containing frames from before the app went into the background.
final class ForegroundCover {
  ForegroundCover(this._conceal, {int Function()? frameNumber})
    : _frameNumber = frameNumber ?? _currentFrame {
    _channel.setMethodCallHandler(_handle);
  }

  static const _channel = MethodChannel('dev.vnvault/foreground');
  static int _currentFrame() =>
      WidgetsBinding.instance.platformDispatcher.frameData.frameNumber;
  final VoidCallback _conceal;
  final int Function() _frameNumber;
  Completer<bool>? _ready;
  Timer? _timeout;
  int? _callback;
  int? _target;

  Future<bool> _handle(MethodCall call) async {
    if (call.method != 'prepare') throw MissingPluginException();
    _finish(false);
    _conceal();
    final ready = _ready = Completer<bool>();
    final binding = WidgetsBinding.instance;
    binding.addTimingsCallback(_rasterized);
    _callback = binding.scheduleFrameCallback((_) {
      _callback = null;
      _target = _frameNumber();
    });
    // Missing render evidence lets UIKit offer a retry under the cover.
    _timeout = Timer(const Duration(seconds: 5), () => _finish(false));
    return ready.future;
  }

  void _rasterized(List<FrameTiming> timings) {
    final target = _target;
    if (target != null &&
        target >= 0 &&
        timings.any((frame) => frame.frameNumber >= target)) {
      _finish(true);
    }
  }

  void _finish(bool safe) {
    final pending = _ready;
    if (pending == null) return;
    _ready = null;
    _target = null;
    _timeout?.cancel();
    final binding = WidgetsBinding.instance;
    if (_callback case final id?) binding.cancelFrameCallbackWithId(id);
    _callback = null;
    binding.removeTimingsCallback(_rasterized);
    pending.complete(safe);
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    _finish(false);
  }
}
