import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// The desktop plugin registers a native stream in onAddStream, which can
/// follow onTrack. Looking up the stream before registration silently fails.
final class DesktopVideoBinding {
  DesktopVideoBinding(this._renderer, this._onFailure);

  final RTCVideoRenderer _renderer;
  final VoidCallback _onFailure;
  MediaStream? _video;
  bool _registered = false;
  bool _closed = false;
  Future<void> _pending = Future.value();

  void track(MediaStream stream) {
    if (_closed) return;
    _video = stream;
    _registered = false;
    _attach(stream);
  }

  void registered(MediaStream stream) {
    final video = _video;
    if (video == null ||
        _registered ||
        video.id != stream.id ||
        video.ownerTag != stream.ownerTag) {
      return;
    }
    _registered = true;
    _attach(video, retry: true);
  }

  void _attach(MediaStream stream, {bool retry = false}) {
    _pending = _pending.then((_) async {
      if (!identical(_video, stream)) return;
      if (retry && _renderer.videoWidth > 0 && _renderer.videoHeight > 0) {
        return;
      }
      try {
        // The desktop plugin selects the stream's first video track for ''.
        await _renderer.setSrcObject(stream: stream, trackId: '');
      } on Object {
        if (identical(_video, stream)) _onFailure();
      }
    });
  }

  Future<void> close() {
    _closed = true;
    _video = null;
    return _pending;
  }
}
