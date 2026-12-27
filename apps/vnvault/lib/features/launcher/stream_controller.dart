import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/origins.dart';
import '../../core/platform.dart';
import '../connections/connection_controller.dart';
import '../library/library_model.dart';
import '../settings/settings_controller.dart';
import 'runtime.dart';

part 'stream_controller.g.dart';

enum HostState { idle, suspended, running, waiting }

enum StreamAction { start, resume, takeover, stop }

sealed class StreamPreparation {
  const StreamPreparation();
}

final class StreamReady extends StreamPreparation {
  const StreamReady({
    required this.endpoint,
    required this.token,
    required this.lease,
  });

  final Uri endpoint;
  final String token;
  final String lease;
}

final class StreamTakeoverRequired extends StreamPreparation {
  const StreamTakeoverRequired({required this.host});
  final StreamHost host;
}

final class StreamChanged extends StreamPreparation {
  const StreamChanged();
}

final class StreamCancelled extends StreamPreparation {
  const StreamCancelled();
}

/// Only authenticated, live records for the current connection can be used.
class StreamHost {
  const StreamHost._(
    this.id,
    this.name,
    this.entry,
    this.state,
    this.generation,
  );

  final String id, name, generation;
  final int? entry;
  final HostState state;

  bool get needsTakeover =>
      state == HostState.running || state == HostState.waiting;

  static bool connected(
    LibraryConnection server, {
    required bool runtimeLocked,
  }) => server.online && !(isDesktop && runtimeLocked);

  static Future<List<StreamHost>> list(
    LibraryConnection server, {
    required GameRuntime runtime,
  }) async {
    if (!connected(server, runtimeLocked: runtime.locked)) return const [];
    final records = objects(jsonDecode(await server.client.play.hosts()));
    if (!connected(server, runtimeLocked: runtime.locked)) return const [];
    final hosts = <StreamHost>[];
    for (final row in records) {
      final id = label(row['id']);
      final name = label(row['name']);
      if (row['online'] != true || id.isEmpty) continue;
      final state = HostState.values
          .where((s) => s.name == row['state'])
          .firstOrNull;
      if (state == null ||
          (row['status'] != null && row['status'] != state.name)) {
        continue;
      }
      final entry = row['entryId'];
      final generation = label(row['generation']);
      if (state != HostState.idle && generation.isEmpty) continue;
      if (state == HostState.idle
          ? entry != null
          : entry is! int || entry <= 0) {
        continue;
      }
      hosts.add(
        StreamHost._(
          id,
          name.isEmpty ? id : name,
          entry as int?,
          state,
          generation,
        ),
      );
    }
    return hosts;
  }
}

@Riverpod(keepAlive: true)
class RemoteStream extends _$RemoteStream {
  @override
  void build() {
    ref.watch(connectionProvider);
    ref.watch(gameRuntimeProvider);
  }

  LibraryConnection get _server => ref.read(connectionProvider);
  GameRuntime get _runtime => ref.read(gameRuntimeProvider);

  bool get connected =>
      StreamHost.connected(_server, runtimeLocked: _runtime.locked);

  ({bool webRtc, bool software, bool highFrameRate}) get preferences {
    final prefs = ref.read(settingsProvider);
    return (
      webRtc: prefs.webRtc,
      software: prefs.software,
      highFrameRate: prefs.highFrameRate,
    );
  }

  Future<List<StreamHost>> hosts() =>
      StreamHost.list(_server, runtime: _runtime);

  Future<Fields> control(
    int id,
    String host,
    StreamAction action, {
    String? generation,
  }) => controlStream(
    _server,
    id: id,
    host: host,
    action: action,
    webRtc: ref.read(settingsProvider).webRtc,
    generation: generation,
  );

  Future<void> detach(String lease) => _server.detach(lease);

  /// Verifies host availability, checks whether takeover confirmation is
  /// required, acquires a lease, and validates the streaming endpoint.
  /// If validation fails after a lease is acquired, the lease is detached.
  Future<StreamPreparation> prepare(
    int id,
    StreamHost selected, {
    bool confirmedTakeover = false,
  }) async {
    final server = _server;
    final runtime = _runtime;
    if (!StreamHost.connected(server, runtimeLocked: runtime.locked)) {
      return const StreamCancelled();
    }
    final host = selected.id;
    var generation = selected.generation;
    var action = selected.state == HostState.idle
        ? StreamAction.start
        : StreamAction.resume;
    if (action == StreamAction.resume) {
      final refreshed = (await hosts())
          .where((h) => h.id == host && h.entry == id)
          .firstOrNull;
      if (!StreamHost.connected(server, runtimeLocked: runtime.locked)) {
        return const StreamCancelled();
      }
      if (refreshed == null) return const StreamChanged();
      generation = refreshed.generation;
      if (refreshed.needsTakeover) {
        if (!confirmedTakeover) return StreamTakeoverRequired(host: refreshed);
        action = StreamAction.takeover;
      }
    }
    final result = await control(id, host, action, generation: generation);
    final lease = label(result['lease']);
    if (lease.isEmpty) throw const FormatException();
    server.rememberLease(lease, id, host);
    try {
      if (server.closed || (isDesktop && runtime.locked)) {
        await server.detach(lease);
        return const StreamCancelled();
      }
      final endpoint = parseStreamEndpoint(label(result['endpoint']));
      return StreamReady(
        endpoint: endpoint,
        token: label(result['token']),
        lease: lease,
      );
    } catch (_) {
      await server.detach(lease);
      rethrow;
    }
  }
}

Future<Fields> controlStream(
  LibraryConnection server, {
  required int id,
  required String host,
  required StreamAction action,
  required bool webRtc,
  String? generation,
}) async {
  if (action != StreamAction.start &&
      (generation == null || generation.isEmpty)) {
    throw StateError('Refresh the host session');
  }
  final operation = webRtc && action != StreamAction.stop
      ? '${action.name}:webrtc'
      : action.name;
  final payload = jsonDecode(
    await server.controlClient.play.control(
      host,
      id,
      action == StreamAction.start ? operation : '$operation:$generation',
    ),
  );
  return payload as Fields;
}
