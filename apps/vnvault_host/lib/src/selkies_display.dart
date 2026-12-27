import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'session.dart';

/// One dedicated Selkies display controlled over loopback HTTP.
abstract interface class ManagedDisplay implements Display {
  Future<void> validateTransport({required bool webRtc});
  Future<void> selectTransport({required bool webRtc});
  void close();
}

/// Control-plane requests never leave loopback or follow redirects.
final class SelkiesDisplay implements ManagedDisplay {
  SelkiesDisplay(this._port, this._master) {
    if (_master.isEmpty || _port < 1 || _port > 65535) {
      throw ArgumentError('Invalid host configuration');
    }
  }
  final int _port;
  final String _master;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..findProxy = (_) => 'DIRECT';

  Future<String> _send(
    String path, {
    Object? body,
    required Duration timeout,
  }) async {
    final url = Uri.http('127.0.0.1:$_port', '/api/$path');
    var timedOut = false;
    HttpClientRequest? request;
    final operation = () async {
      final req = await _http.openUrl(body == null ? 'GET' : 'POST', url);
      if (timedOut) {
        req.abort();
        return '';
      }
      request = req;
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_master');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final response = await req.close();
      final result = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Selkies control request returned ${response.statusCode}',
        );
      }
      return result;
    }();
    try {
      return await operation.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      request?.abort();
      unawaited(operation.catchError((Object _) => ''));
      rethrow;
    }
  }

  String _targetMode({required bool webRtc}) =>
      webRtc ? 'webrtc' : 'websockets';

  Future<Map<String, dynamic>> _readStatus() async =>
      jsonDecode(await _send('status', timeout: const Duration(seconds: 3)))
          as Map<String, dynamic>;

  void _checkTransportSupported(Map<String, dynamic> status, String target) {
    if (status['current_mode'] == target) return;
    final modes = status['available_modes'];
    if (status['enable_dual_mode'] != true ||
        modes is! List<dynamic> ||
        !modes.contains(target)) {
      throw StateError('Requested Selkies transport is unavailable');
    }
  }

  /// Reject an unavailable transport before running save sync or spawning.
  @override
  Future<void> validateTransport({required bool webRtc}) async {
    _checkTransportSupported(await _readStatus(), _targetMode(webRtc: webRtc));
  }

  /// Call after revoking the previous attachment, before granting a new one.
  /// A mode switch restarts the transport for this entire dedicated display.
  @override
  Future<void> selectTransport({required bool webRtc}) async {
    final target = _targetMode(webRtc: webRtc);
    final status = await _readStatus();
    if (status['current_mode'] == target) return;
    _checkTransportSupported(status, target);
    final result = jsonDecode(
      await _send(
        'switch',
        body: {'mode': target},
        timeout: const Duration(seconds: 10),
      ),
    ) as Map<String, dynamic>;
    if (result['status'] != 'success' || result['mode'] != target) {
      throw StateError('Selkies did not confirm the requested transport');
    }
  }

  @override
  Future<void> replaceToken(String? token) async {
    await _send(
      'tokens',
      body: {
        ?token: {'role': 'controller', 'slot': null, 'mk_control': true},
      },
      timeout: const Duration(seconds: 3),
    );
    if (token != null) return;
    // Table replacement can precede socket closure. Never acknowledge a
    // handoff while the previous client still has access to the display.
    final deadline = Stopwatch()..start();
    while ((await controllers()).isNotEmpty) {
      if (deadline.elapsed >= const Duration(seconds: 2)) {
        throw StateError('Display controller failed to disconnect');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  Future<List<String>> controllers() async {
    final data = jsonDecode(
      await _send('sessions', timeout: const Duration(seconds: 3)),
    ) as Map<String, dynamic>;
    final clients = (data['sessions'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    return clients.map((entry) {
      final id = entry['id'];
      if (entry['role'] != 'controller' ||
          !(id is int || id is String && id.isNotEmpty)) {
        throw StateError('Unexpected session');
      }
      return id.toString();
    }).toList();
  }

  @override
  void close() => _http.close(force: true);
}
