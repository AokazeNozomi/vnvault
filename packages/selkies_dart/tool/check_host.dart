import 'dart:async';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';

SelkiesAuth _authFromEnv() {
  final token = Platform.environment['SELKIES_TOKEN'] ?? '';
  final user = Platform.environment['SELKIES_USER'] ?? '';
  final password = Platform.environment['SELKIES_PASSWORD'] ?? '';
  if (token.isNotEmpty && (user.isNotEmpty || password.isNotEmpty)) {
    throw const FormatException('Use a token or a username and password');
  }
  if (token.isNotEmpty) return SelkiesTokenAuth(token);
  if (user.isNotEmpty || password.isNotEmpty) {
    return SelkiesBasicAuth(username: user, password: password);
  }
  return const SelkiesAnonymousAuth();
}

/// Smoke-test an isolated host. Supply credentials via process environment.
Future<void> main(List<String> args) async {
  final auth = _authFromEnv();
  for (var attempt = 1; attempt <= 2; attempt++) {
    final ready = Completer<void>();
    var frames = 0;
    final session = await SelkiesSession.connect(
      Uri.parse(args.single),
      auth: auth,
      accept: (packet) {
        if (packet is H264Frame && ++frames == 3) ready.complete();
        return true;
      },
    );
    // A static display may send just one picture on reattachment. Ask the
    // real host for refreshes so the three-frame check remains meaningful.
    final refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (session.acceptedFrames < 3) session.requestKeyframe();
    });
    try {
      final result =
          await Future.any([
            ready.future.then((_) => 'ready'),
            session.done,
          ]).timeout(
            SelkiesSession.defaultStartupTimeout + const Duration(seconds: 5),
          );
      if (result != 'ready') throw StateError(result);
      stdout.writeln(
        'Connection $attempt: ${session.controls.width}x${session.controls.height}, '
        '${session.acceptedFrames} video, ${session.audioPackets} audio, '
        '${session.droppedPackets} dropped, input ${session.controls.hasInput}',
      );
    } finally {
      refresh.cancel();
      session.close();
    }
    if (attempt == 1) await Future<void>.delayed(const Duration(seconds: 1));
  }
}
