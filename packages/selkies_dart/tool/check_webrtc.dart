import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';

/// Verifies signaling and SDP only. A peer connection is needed to play media.
Future<void> main(List<String> args) async {
  final client = await SelkiesSignaling.connect(
    Uri.parse(args.single),
    username: Platform.environment['SELKIES_USER'] ?? '',
    password: Platform.environment['SELKIES_PASSWORD'] ?? '',
    token: Platform.environment['SELKIES_TOKEN'] ?? '',
  );
  try {
    final offer = await client.messages
        .firstWhere((message) => message.containsKey('sdp'))
        .timeout(const Duration(seconds: 20));
    final sdp = offer['sdp'] as Map<String, dynamic>;
    final description = sdp['sdp'] as String;
    if (sdp['type'] != 'offer' || !description.contains('m=video ')) {
      throw StateError('Missing video offer');
    }
    stdout.writeln(
      'WebRTC offer received, audio ${description.contains('m=audio ')}, '
      'data channel ${description.contains('m=application ')}',
    );
  } finally {
    client.close();
  }
}
