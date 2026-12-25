import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'src/keyframe_requests.dart';

part 'src/session.dart';
part 'src/controls.dart';
part 'src/signaling.dart';

/// Primary encoded media extracted from a Selkies 2.3.1 binary message.
/// Payloads may be views into the original message. Treat both as immutable.
sealed class MediaPacket {
  const MediaPacket(this.bytes);
  final Uint8List bytes;
}

final class H264Frame extends MediaPacket {
  const H264Frame(super.bytes, this.id, this.width, this.height, this.keyFrame);
  final int id;
  final int width;
  final int height;
  final bool keyFrame;
}

final class OpusPacket extends MediaPacket {
  const OpusPacket(super.bytes, {this.sampleTimestamp, required this.quiet});

  /// Optional 32-bit timestamp in samples, not a video presentation time.
  final int? sampleTimestamp;
  final bool quiet;
}

/// One parser per connection. Negotiate full-frame H.264 and stereo Opus.
/// Interleaved complete audio messages do not disturb a fragmented video frame.
final class SelkiesMediaParser {
  static const _maxBytes = 8 * 1024 * 1024;
  BytesBuilder? _partial;

  void reset() => _partial = null;

  /// Returns null for non-media messages and incomplete fragments.
  MediaPacket? add(Uint8List message) {
    try {
      if (message.isEmpty || message.length > _maxBytes) {
        throw const FormatException('Invalid message size');
      }
      if (message.first != 9) return _decode(message);
      if (message.length < 3) throw const FormatException('Truncated fragment');
      final flags = message[1];
      if ((flags & 2) != 0) {
        if (_partial != null) {
          throw const FormatException('Overlapping fragments');
        }
        _partial = BytesBuilder();
      }
      final parts = _partial;
      if (parts == null || parts.length + message.length - 2 > _maxBytes) {
        throw const FormatException('Unpaired or oversized fragment');
      }
      parts.add(Uint8List.sublistView(message, 2));
      if ((flags & 1) == 0) return null;
      reset();
      return _decode(parts.takeBytes());
    } on FormatException {
      reset();
      rethrow;
    }
  }

  MediaPacket? _decode(Uint8List message) {
    final header = ByteData.sublistView(message);
    switch (message.first) {
      case 4:
        if (message.length <= 12 ||
            message[1] >> 4 != 1 ||
            header.getUint16(4) != 0 ||
            header.getUint16(6) == 0 ||
            header.getUint16(8) == 0) {
          throw const FormatException('Expected a whole H.264 frame');
        }
        return H264Frame(
          Uint8List.sublistView(message, 12),
          header.getUint16(2),
          header.getUint16(6),
          header.getUint16(8),
          (message[1] & 7) == 1,
        );
      case 1:
        // pcmflux marks a pause before the final encoded audio. The marker
        // itself carries no Opus. Leave video fragments and queued audio alone.
        if (message.length == 2 && message[1] == 0x80) return null;
        if (message.length < 3) {
          throw const FormatException('Truncated Opus packet');
        }
        final blocks = message[1] & 0x7f;
        var start = 2;
        int? timestamp;
        // A reliable WebSocket already carries earlier packets. Strip RED copies.
        if (blocks > 0) {
          start = 7 + blocks * 4;
          if (start >= message.length || message[start - 1] >= 128) {
            throw const FormatException('Invalid RED headers');
          }
          timestamp = header.getUint32(2);
          for (var i = 0; i < blocks; i++) {
            final offset = 6 + i * 4;
            if (message[offset] < 128) {
              throw const FormatException('Missing RED block');
            }
            start += header.getUint16(offset + 2) & 0x3ff;
          }
          if (start >= message.length) {
            throw const FormatException('Truncated RED packet');
          }
        }
        return OpusPacket(
          Uint8List.sublistView(message, start),
          sampleTimestamp: timestamp,
          quiet: message[1] >= 128,
        );
      case 3:
      case 8:
      case 9:
        throw const FormatException(
          'Unexpected JPEG, still tile or nested fragment',
        );
      default:
        return null;
    }
  }
}
