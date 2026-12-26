import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:vnvault_client/vnvault_client.dart';

const handoffPort = 8080;
const handoffHost = 'fixture';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

String randomToken() {
  final random = Random.secure();
  return base64Url.encode(List.generate(36, (_) => random.nextInt(256)));
}

final class BearerKeyProvider implements ClientAuthKeyProvider {
  const BearerKeyProvider(this.key);
  final String key;

  @override
  Future<String?> get authHeaderValue async => 'Bearer $key';
}

Client handoffClient(int port, String key) => Client(
  'http://127.0.0.1:$port/',
  // A hosted start or stop can include save transfers and cleanup.
  connectionTimeout: const Duration(seconds: 130),
)..authKeyProvider = BearerKeyProvider(key);

// Force more than one transfer block. Verify bytes, not just server metadata.
File saveSlot(Directory game) => File(p.join(game.path, 'Saves', 'slot01.dat'));
String saveContent(String stage) => '$stage\n${'あ' * 6000}';

Future<void> writeSave(Directory game, String stage) async {
  final slot = saveSlot(game);
  await slot.parent.create(recursive: true);
  await slot.writeAsString(saveContent(stage), flush: true);
}

Future<void> verifySave(Directory game, String stage) async {
  check(
    await saveSlot(game).readAsString() == saveContent(stage),
    'Wrong local save for $stage',
  );
}

String receiveLine() =>
    stdin.readLineSync() ?? (throw StateError('Peer disconnected'));

final class HandoffPeer {
  HandoffPeer(this.process)
    : output = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ) {
    unawaited(process.stderr.drain<void>());
  }
  final Process process;
  final StreamIterator<String> output;

  Future<void> expect(String message) async {
    final next = await output.moveNext().timeout(
      const Duration(seconds: 150),
      onTimeout: () => throw TimeoutException('Peer timed out at $message'),
    );
    if (!next || output.current != message) {
      final type =
          next && RegExp(r'^failed [A-Za-z_]+$').hasMatch(output.current)
          ? output.current
          : 'disconnected';
      throw StateError('Peer $type at $message');
    }
  }

  Future<void> finish() async {
    await process.stdin.close();
    check(
      await process.exitCode.timeout(const Duration(seconds: 30)) == 0,
      'Peer exited with an error',
    );
  }

  Future<void> close() async {
    try {
      await process.stdin.close();
    } on IOException {
      // The peer may already be gone.
    }
    await output.cancel();
    await process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
  }
}

Future<String> runDocker(List<String> args, {Map<String, String>? env}) async {
  final result = await Process.run('docker', args, environment: env);
  if (result.exitCode != 0) {
    throw StateError('Docker ${args.first} failed. ${result.stderr}');
  }
  return (result.stdout as String).trim();
}
