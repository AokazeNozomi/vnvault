import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:vnvault_client/validation.dart';

import '../filesystem/random_token.dart';
import 'agent_budget.dart';

String _nonce() => randomBase64UrlToken(24, false);

class _Command {
  _Command(this.action, this.entry, this.webRtc);
  final bool webRtc;
  final String id = _nonce();
  final String action;
  final int entry;
  final answer = Completer<String>();
  Map<String, Object> toJson() => {
    'command': id,
    'action': action,
    'entryId': entry,
    'webRtc': webRtc,
  };
}

/// One service owns the registry. A restart stops orphaned sessions on the
/// next agent poll. Never reuse a display or game directory across accounts.
class HostBroker {
  factory HostBroker(String config, {int Function()? milliseconds}) {
    final elapsed = Stopwatch()..start();
    try {
      return HostBroker._(
        config,
        milliseconds ?? () => elapsed.elapsedMilliseconds,
      );
    } catch (_) {
      throw const FormatException('Invalid VNV_HOSTS configuration');
    }
  }

  HostBroker._(String config, int Function() milliseconds) {
    final items = jsonDecode(config) as List<dynamic>;
    final credentials = <Digest>{};
    final displays = <Uri>{};
    for (final item in items.cast<Map<String, dynamic>>()) {
      final host = _Host(item, milliseconds);
      if (_hosts.containsKey(host.id) ||
          !credentials.add(host.secret) ||
          !displays.add(host.endpoint)) {
        throw const FormatException('Repeated host, credential or display');
      }
      _hosts[host.id] = host;
    }
  }
  static final instance = HostBroker(Platform.environment['VNV_HOSTS'] ?? '[]');
  final _hosts = <String, _Host>{};

  String list(String user) => jsonEncode([
    for (final host in _hosts.values)
      if (host.account == user) host.describe(),
  ]);
  List<Map<String, Object?>> overview() => [
    for (final host in _hosts.values) host.describe(),
  ];

  String poll(String id, String report) {
    final host = _hosts[id];
    if (host == null || report.length > 4096) {
      throw StateError('Host unavailable');
    }
    final decoded = jsonDecode(report);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid host report');
    }
    return jsonEncode(host.report(decoded));
  }

  String saveOwner(String id, String secret, int entry) {
    final host = _hosts[id];
    if (host == null ||
        host.entry != entry ||
        !host.online ||
        host.state == 'unknown' ||
        !host.accepts(secret) ||
        !host.budget.take(transfer: true)) {
      throw StateError('Host unavailable');
    }
    // An authenticated block transfer is also proof of life. Never revive an
    // expired grant from the save endpoint.
    host.heartbeat();
    return host.account;
  }

  Future<String> control(
    String owner,
    String host,
    int entry,
    String action,
  ) async {
    final target = _hosts[host];
    if (target == null || entry < 1 || target.account != owner) {
      throw StateError('Unavailable');
    }
    // Check the state and reserve the command together, before yielding.
    // A stale Resume button must never evict a newly attached player.
    if (action.startsWith('detach:')) {
      if (action.substring(7) != target.lease) return '{"state":"superseded"}';
      if (target.entry != entry) throw StateError('Unavailable');
      return target.issue(entry, 'detach');
    }
    if (action == 'start' || action == 'start:webrtc') {
      if (target.entry != null || target.state != 'idle') {
        throw StateError('Host busy');
      }
      return target.issue(entry, 'start', webRtc: action.endsWith(':webrtc'));
    }
    // A confirmation made before a handoff, detach or restart must never
    // affect the replacement session, even if it runs the same game.
    final split = action.lastIndexOf(':');
    if (target.entry != entry ||
        split <= 0 ||
        action.substring(split + 1) != target.generation) {
      throw StateError('Session changed');
    }
    final operation = action.substring(0, split);
    if (operation == 'stop') return target.issue(entry, 'stop');
    final allowed = switch (operation) {
      'resume' || 'resume:webrtc' => target.state == 'suspended',
      'takeover' || 'takeover:webrtc' =>
        target.state == 'running' || target.state == 'waiting',
      _ => false,
    };
    if (!allowed) {
      throw StateError('Unavailable');
    }
    return target.issue(entry, 'resume', webRtc: operation.endsWith(':webrtc'));
  }

  Future<void> interrupt(String id, String action, String generation) async {
    final target = _hosts[id];
    if (target == null ||
        target.entry == null ||
        generation != target.generation ||
        !{'detach', 'stop'}.contains(action)) {
      throw StateError('Unavailable');
    }
    await target.issue(target.entry!, action);
  }
}

class _Host {
  _Host(Map<String, dynamic> config, this.milliseconds)
    : id = config['id'] as String,
      name = config['name'] as String,
      account = config['owner'] as String,
      endpoint = _parseEndpoint(config['endpoint']),
      secret = sha256.convert(utf8.encode(config['secret'] as String)) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id) ||
        (config['secret'] as String).length < 32 ||
        (config['secret'] as String).length > 512 ||
        account.trim().isEmpty) {
      throw const FormatException('Invalid host configuration');
    }
  }

  static Uri _parseEndpoint(Object? raw) {
    if (raw is! String || raw.contains('\\')) {
      throw const FormatException('Invalid host configuration');
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || (uri.scheme != 'wss' && uri.scheme != 'ws')) {
      throw const FormatException('Invalid host configuration');
    }
    return validateSecureOrigin(
      uri,
      allowPath: true,
      allowLocalhost: false,
      allowWebSocket: true,
    );
  }

  final String id, name, account;
  final Uri endpoint;
  final Digest secret;
  final budget = AgentBudget();
  final int Function() milliseconds;
  int? _lastSeen;
  void heartbeat() => _lastSeen = milliseconds();
  String state = 'idle';
  // Public concurrency marker. Never expose a display token or detach lease.
  String generation = _nonce();
  String? lease;
  int? entry;
  _Command? pending;
  bool get online => _lastSeen != null && milliseconds() - _lastSeen! < 8000;

  bool accepts(Object? key) =>
      key is String &&
      key.length <= 512 &&
      sha256.convert(utf8.encode(key)) == secret;

  Map<String, Object?> describe() => {
    'id': id,
    'name': name,
    'online': online,
    'status': online ? state : 'offline',
    'state': state,
    'entryId': entry,
    'generation': generation,
  };

  Future<String> issue(
    int requested,
    String action, {
    bool webRtc = false,
  }) async {
    if (!online || pending != null || state == 'unknown') {
      throw StateError('Host unavailable');
    }
    final cmd = _Command(action, requested, webRtc);
    generation = _nonce();
    entry = requested;
    pending = cmd;
    lease = null;
    // Launch and stop can transfer many save blocks. Keep the short
    // disconnect deadline even while allowing a responsive host to finish.
    final deadline = action == 'start' || action == 'stop'
        ? const Duration(minutes: 2)
        : const Duration(seconds: 30);
    final watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      if (pending == cmd && !online && !cmd.answer.isCompleted) {
        cmd.answer.completeError(TimeoutException('Host disconnected'));
      }
    });
    try {
      return await cmd.answer.future.timeout(deadline);
    } on TimeoutException {
      if (pending == cmd) {
        pending = null;
        state = 'unknown';
        _lastSeen = null;
      }
      rethrow;
    } finally {
      watchdog.cancel();
    }
  }

  Map<String, Object> report(Map<String, dynamic> data) {
    if (!accepts(data['secret'])) throw StateError('Unauthorized host');
    if (!budget.take(transfer: false)) throw StateError('Host poll limit');
    final current = data['state'];
    if (current is! String ||
        !{'running', 'suspended', 'waiting', 'idle'}.contains(current)) {
      throw const FormatException('Invalid state');
    }
    if (!online && entry != null) {
      state = 'unknown';
      lease = null;
      final activePending = pending;
      if (activePending != null && !activePending.answer.isCompleted) {
        activePending.answer.completeError(StateError('Host disconnected'));
      }
      pending = null;
    }
    heartbeat();
    final cmd = pending;
    if (cmd != null) {
      if (data['ack'] != cmd.id) return cmd.toJson();
      pending = null;
      // A dialog opened while the host was working still showed the old
      // session. Require a fresh read after the result is known.
      generation = _nonce();
      final attaching = cmd.action == 'start' || cmd.action == 'resume';
      final token = data['token'];
      if (data['failed'] == true ||
          (current != 'idle' && data['entryId'] != cmd.entry) ||
          (cmd.action == 'stop' && current != 'idle') ||
          (cmd.action == 'detach' &&
              current != 'suspended' &&
              current != 'idle') ||
          (attaching &&
              (token is! String || token.isEmpty || current != 'waiting'))) {
        cmd.answer.completeError(StateError('Host rejected command'));
      } else {
        if (attaching) lease = _nonce();
        cmd.answer.complete(
          jsonEncode({
            'state': current,
            if (attaching) ...{
              'endpoint': endpoint.toString(),
              'token': token,
              'lease': lease,
            },
          }),
        );
      }
    }
    if (current == 'idle') {
      lease = null;
      entry = null;
    } else if (entry == null ||
        data['entryId'] != entry ||
        (current != 'suspended' && lease == null) ||
        state == 'unknown') {
      // Failed handoffs cannot leave a live display with no owner. Only an
      // acknowledged attach may transition from suspended to waiting/running.
      lease = null;
      state = 'unknown';
      return {'action': 'stop', 'command': 'orphan', 'entryId': 0};
    }
    if (current == 'suspended') {
      if (state != 'suspended') generation = _nonce();
      lease = null;
    }
    state = current;
    return {};
  }
}
