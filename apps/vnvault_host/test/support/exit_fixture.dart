import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_host/src/linux_game.dart';
import 'package:vnvault_host/src/selkies_display.dart';
import 'package:vnvault_host/src/session.dart';

/// Minimal parent fixture for `agent_exit_test.dart` so abrupt-exit cleanup
/// stays exercised without keeping the legacy standalone CLI prototype.
Future<void> main(List<String> args) async {
  if (args.firstOrNull == supervisorFlag) return superviseGame(args.sublist(1));
  final display = SelkiesDisplay(
    int.parse(Platform.environment['SELKIES_PORT'] ?? '8080'),
    Platform.environment['SELKIES_MASTER_TOKEN'] ?? '',
  );
  LinuxGame? game;
  StreamSubscription<String>? input;
  try {
    await display.replaceToken(null);
    final process = await LinuxGame.start(args);
    game = process;
    final session = Session(display, process);
    await session.detach();
    final events = StreamController<String>();
    input = stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          events.add,
          onDone: () => events.add('stop'),
          onError: (Object _) => events.add('stop'),
        );
    unawaited(
      process.exitCode.then((_) {
        if (!events.isClosed) events.add('stop');
      }),
    );
    await for (final event in events.stream) {
      if (event == 'attach') {
        await session.attach();
        await session.poll();
      } else if (event == 'stop') {
        break;
      }
    }
    await events.close();
  } finally {
    await input?.cancel();
    try {
      await display.replaceToken(null);
    } finally {
      display.close();
      await game?.stop();
    }
  }
}
