import 'dart:async';

/// Keep a pending broker command alive during save sync and transport changes.
/// Never run a second copy of the command returned by a heartbeat. Serialize
/// the final acknowledgement with the last poll, including on failure.
Future<T> withCommandHeartbeat<T extends Object>(
  Future<T> Function() execute,
  Future<void> Function() heartbeat, {
  Duration interval = const Duration(seconds: 2),
}) async {
  // Materialize a nullable future so the timeout sentinel is valid even
  // when the supplied operation returns a non-nullable concrete type.
  final operation = execute().then<T?>((value) => value);
  while (true) {
    final result = await operation.timeout(interval, onTimeout: () => null);
    if (result != null) return result;
    try {
      await heartbeat();
    } catch (_) {
      // Let the in-flight command finish before the caller revokes access,
      // stops the tree and closes the RPC connection.
      await operation;
      rethrow;
    }
  }
}

/// Natural exit and idle expiry have no outstanding command. Keep the
/// previous assignment live until save capture finishes. A user action may
/// race the drain. Acknowledge a matching stop or detach from the idle state,
/// but never grant a new controller on the process that just exited.
Future<Map<String, dynamic>> finishWithHeartbeat({
  required int entry,
  required Future<void> Function() finish,
  required Future<Map<String, dynamic>> Function() poll,
  Duration interval = const Duration(seconds: 2),
}) async {
  Map<String, dynamic>? queued;
  await withCommandHeartbeat(
    () async {
      await finish();
      return true;
    },
    () async {
      final request = await poll();
      if (queued != null && queued!['command'] != request['command']) {
        throw StateError('Broker changed command during shutdown');
      }
      if (request.isNotEmpty) queued = request;
    },
    interval: interval,
  );
  final cmd = queued;
  if (cmd == null) return {};
  final closed =
      cmd['entryId'] == entry &&
      (cmd['action'] == 'stop' || cmd['action'] == 'detach');
  return {'ack': cmd['command'], if (!closed) 'failed': true};
}
