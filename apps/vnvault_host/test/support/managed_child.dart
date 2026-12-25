import 'dart:convert';
import 'dart:io';

import 'package:vnvault_host/src/game_supervisor.dart' show childSignal;

/// Scope fault injection to a directly owned helper in this test's agent.
/// Linux records children against the thread that created them.
void signalManagedChild(Process agent, String script, ProcessSignal signal) {
  final children = <int>{};
  for (final task in Directory('/proc/${agent.pid}/task').listSync()) {
    final ids = File('${task.path}/children').readAsStringSync();
    children.addAll(ids.split(' ').where((s) => s.isNotEmpty).map(int.parse));
  }
  final target = children.singleWhere((id) {
    final args = File('/proc/$id/cmdline')
        .readAsStringSync(encoding: latin1)
        .split('\x00');
    return args.any((arg) => arg.endsWith('/src/$script.dart'));
  });
  childSignal(target, agent.pid)(signal);
}
