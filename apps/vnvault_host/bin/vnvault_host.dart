import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vnvault_host/linux_game.dart';
import 'package:vnvault_host/selkies_display.dart';
import 'package:vnvault_host/session.dart';

/// Private line-oriented IPC. Only a trusted launcher may read or write it.
Future<void> main(List<String> args) async {
  if (args.firstOrNull == supervisorFlag) return superviseGame(args.sublist(1));
  final display = SelkiesDisplay(
    int.parse(Platform.environment['SELKIES_PORT'] ?? '8080'),
    Platform.environment['SELKIES_MASTER_TOKEN'] ?? '',
  );
  LinuxGame? game;
  try {
    await display.replaceToken(null);
    final process = await LinuxGame.start(args);
    game = process;
    final session = Session(display, process);
    await session.detach();
    await supervise(session, process);
  } finally {
    try {
      await display.replaceToken(null);
    } finally {
      display.close();
      await game?.stop();
    }
  }
}

Future<void> supervise(Session session, LinuxGame game) async {
  final events = StreamController<String>();
  void end() => events.add('stop');
  final input = stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(events.add, onDone: end, onError: (Object _) => end());
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) => end()),
  ];
  unawaited(
    game.exitCode.then((_) {
      if (!events.isClosed) end();
    }),
  );
  var pending = false;
  final timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (!pending) {
      pending = true;
      events.add('_poll');
    }
  });
  void report([String? token]) => stdout.writeln(
    jsonEncode({'state': session.state.name, 'pid': game.id, 'token': ?token}),
  );
  report();
  try {
    await for (final event in events.stream) {
      switch (event) {
        case 'stop':
          return;
        case 'attach':
          report(await session.attach());
        case 'detach':
          await session.detach();
          report();
        case 'status':
          report();
        case '_poll':
          final old = session.state;
          await session.poll();
          pending = false;
          if (session.state != old) report();
        default:
          stdout.writeln('{"error":"Unknown command"}');
      }
    }
  } finally {
    timer.cancel();
    for (final sub in signals) {
      await sub.cancel();
    }
    await input.cancel();
    unawaited(events.close());
  }
}
