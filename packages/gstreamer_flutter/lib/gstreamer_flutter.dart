import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/bindings.g.dart';

/// One live H.264 (Annex B) / stereo Opus session per Flutter engine.
/// Hardware decoding is mandatory unless [open] explicitly requests software.
final class PacketPlayer {
  PacketPlayer._(this._id, this.textureId, this.decoder);

  static const _channel = MethodChannel('gstreamer_flutter/player');
  static final _bindings = PacketBindings(
    Platform.isIOS
        ? DynamicLibrary.process()
        : DynamicLibrary.open(
            Platform.isWindows
                ? 'gstreamer_flutter_plugin.dll'
                : 'libgstreamer_flutter_plugin.so',
          ),
  );

  // Serialize native open/close across attachments so a rapid reopen waits for
  // any in-flight open and pending close before calling native 'open'.
  static final _pendingCloses = <Future<void> Function()>[];
  static final _pendingOpens = <Future<void> Function()>[];
  static bool _lifecycleRunning = false;

  static Future<T> _enqueue<T>(
    List<Future<void> Function()> queue,
    Future<T> Function() action, {
    bool yieldAfterComplete = false,
  }) {
    final completer = Completer<T>();
    queue.add(() async {
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
      if (yieldAfterComplete) {
        // Let the caller's immediate continuation enqueue a close (e.g. for a
        // cancelled open) before starting the next queued open.
        await Future<void>.microtask(() {});
      }
    });
    _pumpLifecycle();
    return completer.future;
  }

  static void _pumpLifecycle() {
    if (_lifecycleRunning) return;
    _lifecycleRunning = true;
    unawaited(() async {
      try {
        while (_pendingCloses.isNotEmpty || _pendingOpens.isNotEmpty) {
          final next = _pendingCloses.isNotEmpty
              ? _pendingCloses.removeAt(0)
              : _pendingOpens.removeAt(0);
          await next();
        }
      } finally {
        _lifecycleRunning = false;
      }
    }());
  }

  final int _id;
  final int textureId;
  final String decoder;
  bool _closed = false;
  Future<void>? _closing;

  static Future<PacketPlayer> open({
    bool audio = true,
    bool software = false,
  }) => _enqueue(_pendingOpens, () async {
    final result = await _channel.invokeMapMethod<String, Object?>('open', {
      'audio': audio,
      'software': software,
    });
    return PacketPlayer._(
      result!['id']! as int,
      result['texture']! as int,
      result['decoder']! as String,
    );
  }, yieldAfterComplete: true);

  /// Returns false on backpressure. Retry this unit before its dependents.
  /// [pts] is relative to the pipeline clock. Omit it to timestamp on arrival.
  bool pushVideo(Uint8List accessUnit, {Duration? pts}) =>
      _push(accessUnit, false, pts);

  /// Expects a single Opus packet without transport headers.
  bool pushAudio(Uint8List packet, {Duration? pts}) => _push(packet, true, pts);

  bool _push(Uint8List bytes, bool audio, Duration? pts) {
    _checkOpen();
    if (bytes.isEmpty || bytes.length > (audio ? 65536 : 8 * 1024 * 1024)) {
      throw ArgumentError.value(bytes.length, 'length');
    }
    if (pts != null && pts.isNegative) throw ArgumentError.value(pts, 'pts');
    final data = malloc<Uint8>(bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      return switch (_bindings.stream_push_packet(
        _id,
        audio ? 1 : 0,
        data,
        bytes.length,
        pts?.inMicroseconds ?? -1,
      )) {
        0 => true,
        1 => false,
        -2 => throw ArgumentError('Invalid timestamp or track disabled'),
        _ => throw StateError('GStreamer rejected packet'),
      };
    } finally {
      malloc.free(data);
    }
  }

  /// Checks for asynchronous pipeline errors and counts decoded video frames.
  Future<int> get decodedFrames async {
    _checkOpen();
    return (await _channel.invokeMethod<int>('frames', _id))!;
  }

  /// Compressed packet counts waiting at the appsrc stage, before decoding.
  Future<({int video, int audio})> get queueDepth async {
    _checkOpen();
    final counts = await _channel.invokeMapMethod<String, int>('queued', _id);
    return (video: counts!['video']!, audio: counts['audio']!);
  }

  void _checkOpen() {
    if (_closed) throw StateError('Player closed');
  }

  Future<void> close() {
    if (_closed) return _closing ?? Future<void>.value();
    _closed = true;
    return _closing = _enqueue(
      _pendingCloses,
      () => _channel.invokeMethod<void>('close', _id),
    );
  }
}

class PacketVideo extends StatelessWidget {
  const PacketVideo({required this.player, super.key});
  final PacketPlayer player;

  @override
  Widget build(BuildContext context) => Texture(textureId: player.textureId);
}
