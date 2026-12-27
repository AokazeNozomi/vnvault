import 'dart:convert';
import 'dart:io';

import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show Client, ClientAuthKeyProvider;
import 'package:vnvault_host/src/agent.dart';
import 'package:vnvault_host/src/agent_watchdog.dart' as watchdog;
import 'package:vnvault_host/src/linux_game.dart';
import 'package:vnvault_host/src/save_recovery.dart';
import 'package:vnvault_host/src/selkies_display.dart';

String _env(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Configure $name');
  return value;
}

Uri _parseRpcBase(String raw) {
  // Dart's Uri parser rewrites backslashes to forward slashes, so reject them
  // on the raw string before parsing.
  final parsed = raw.contains('\\') ? null : Uri.tryParse(raw);
  if (parsed == null || !parsed.path.endsWith('/')) {
    throw StateError('Use a trusted HTTPS RPC base URL ending in /');
  }
  try {
    return validateSecureOrigin(
      parsed,
      allowPath: true,
      allowLocalhost: false,
      allowWebSocket: false,
    );
  } on FormatException {
    throw StateError('Use a trusted HTTPS RPC base URL ending in /');
  }
}

Future<void> main(List<String> args) async {
  if (args.firstOrNull == supervisorFlag) return superviseGame(args.sublist(1));
  if (args.firstOrNull == watchdog.watchdogFlag) return watchdog.main();
  final endpoint = _parseRpcBase(_env('RPC_BASE'));
  final allowed =
      (jsonDecode(
        await File(_env('HOST_TITLES')).readAsString(),
      ) as Map<String, dynamic>).map(
        (id, value) => MapEntry(int.parse(id), HostedTitle.parse(value)),
      );
  final savePaths =
      (jsonDecode(Platform.environment['HOST_SAVE_PATHS'] ?? '{}')
              as Map<String, dynamic>)
          .map((key, value) => MapEntry(int.parse(key), value as String));
  for (final path in savePaths.values) {
    if (!path.startsWith('/') ||
        path == '/' ||
        !await Directory(path).exists()) {
      throw StateError('Invalid HOST_SAVE_PATHS game directory');
    }
  }
  final idleLimit = Duration(
    minutes: int.parse(Platform.environment['HOST_IDLE_MINUTES'] ?? '120'),
  );
  if (idleLimit <= Duration.zero) {
    throw StateError('HOST_IDLE_MINUTES must be positive');
  }
  final recoveryPath = Platform.environment['HOST_SAVE_RECOVERY_DIR'];
  final host = _env('HOST_ID');
  final recovery = recoveryPath == null
      ? null
      : await SaveRecovery.open(recoveryPath, host, savePaths.values);
  final port = int.parse(Platform.environment['SELKIES_PORT'] ?? '8080');
  final master = _env('SELKIES_MASTER_TOKEN');
  final agent = Agent(
    client: Client(endpoint.toString())
      ..authKeyProvider = _AgentKey(_env('HOST_AGENT_KEY')),
    config: AgentConfig(
      id: host,
      secret: _env('HOST_SECRET'),
      savePaths: savePaths,
      titles: allowed,
      idleLimit: idleLimit,
    ),
    display: SelkiesDisplay(port, master),
    watchdog: watchdog.AgentWatchdog(port, master),
    recovery: recovery,
  );
  final signals = [
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
      signal.watch().listen((_) {
        agent.exiting = true;
      }),
  ];
  try {
    await agent.run();
  } finally {
    for (final subscription in signals) {
      await subscription.cancel();
    }
    await agent.close();
  }
}

class _AgentKey implements ClientAuthKeyProvider {
  _AgentKey(this.value);
  final String value;

  @override
  Future<String?> get authHeaderValue async => 'Bearer $value';
}
