import 'package:vnvault_host/src/game_supervisor.dart' as supervisor;

/// Private pipe protocol with the desktop launcher. The executable receives
/// the launcher's approved environment, working directory and argument vector.
Future<void> main(List<String> args) => supervisor.runLocal(args);
