import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../auth/policy.dart';

String _nonce() {
  final random = Random.secure();
  return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
}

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
    return jsonEncode(host.report(jsonDecode(report) as Map<String, dynamic>));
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
    if (target.entry != entry) throw StateError('Unavailable');
    if (action == 'stop') return target.issue(entry, 'stop');
    final allowed = switch (action) {
      'resume' || 'resume:webrtc' => target.state == 'suspended',
      'takeover' || 'takeover:webrtc' =>
        target.state == 'running' || target.state == 'waiting',
      _ => false,
    };
    if (!allowed) {
      throw StateError('Unavailable');
    }
    return target.issue(entry, 'resume', webRtc: action.endsWith(':webrtc'));
  }

  Future<void> interrupt(String id, String action) async {
    final target = _hosts[id];
    if (target == null ||
        target.entry == null ||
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
      endpoint = Uri.parse(config['endpoint'] as String),
      secret = sha256.convert(utf8.encode(config['secret'] as String)) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id) ||
        (config['secret'] as String).length < 32 ||
        (config['secret'] as String).length > 512 ||
        account.trim().isEmpty ||
        endpoint.host.isEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        endpoint.userInfo.isNotEmpty ||
        !(endpoint.scheme == 'wss' ||
            endpoint.scheme == 'ws' &&
                {'127.0.0.1', '::1'}.contains(endpoint.host))) {
      throw const FormatException('Invalid host configuration');
    }
  }
  final String id, name, account;
  final Uri endpoint;
  final Digest secret;
  final budget = AgentBudget();
  final int Function() milliseconds;
  int? _lastSeen;
  void heartbeat() => _lastSeen = milliseconds();
  String state = 'idle';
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
    entry = requested;
    pending = cmd;
    lease = null;
    try {
      return await cmd.answer.future.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      if (pending == cmd) {
        pending = null;
        state = 'unknown';
        _lastSeen = null;
      }
      rethrow;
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
      pending?.answer.completeError(StateError('Host disconnected'));
      pending = null;
    }
    heartbeat();
    final cmd = pending;
    if (cmd != null) {
      if (data['ack'] != cmd.id) return cmd.toJson();
      pending = null;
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
        state == 'unknown') {
      state = 'unknown';
      return {'action': 'stop', 'command': 'orphan', 'entryId': 0};
    }
    state = current;
    return {};
  }
}
