import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/vnvault_client.dart';
import 'package:vnvault_client/installer.dart';

import '../../core/profile.dart';
import '../launcher/runtime.dart';
import '../library/library_repository.dart';
import '../work/work_repository.dart';

part 'connection_controller.g.dart';

@Riverpod(keepAlive: true)
LibraryConnection connection(Ref ref) => throw StateError('No server selected');

class _Token implements ClientAuthKeyProvider {
  _Token(this.key);
  String key;
  @override
  Future<String?> get authHeaderValue async =>
      key.isEmpty ? null : 'Bearer $key';
}

class _Client extends http.BaseClient {
  final _inner = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.followRedirects = false;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

Uri serverOrigin(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.hasQuery ||
      !((uri.scheme == 'https') ||
          (uri.scheme == 'http' &&
              {'127.0.0.1', '::1', 'localhost'}.contains(uri.host)))) {
    throw const FormatException('Use HTTPS or a loopback address.');
  }
  return uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
}

class LibraryConnection {
  LibraryConnection._(
    this.origin,
    this.home,
    this.runtime,
    this.database,
    this.jobs,
    this.preferences,
    this._token,
  ) {
    final direct = origin.scheme == 'http' && origin.port == 8080;
    final rpc = direct ? origin : origin.resolve('api/rpc/');
    client = Client(
      rpc.toString(),
      connectionTimeout: const Duration(seconds: 20),
      httpClientOverride: _Client(),
    )..authKeyProvider = _token;
    installer = GameInstaller(
      root: Directory(p.join(home.path, 'games')),
      webBase: direct ? origin.replace(port: 8082) : origin,
      authorization: () async =>
          await _token.authHeaderValue ?? (throw StateError('Disconnected')),
    );
  }
  final Uri origin;
  final Directory home;
  final GameRuntime runtime;
  final LibraryDatabase database;
  final WorkDatabase jobs;
  final Preferences preferences;
  final _Token _token;
  late final Client client;
  late final GameInstaller installer;
  bool closed = false;
  bool get online => !closed && _token.key.isNotEmpty;
  final _pending = <Future<void>>{};
  final _exclusive = <int>{};

  static Future<LibraryConnection> open({
    required Uri origin,
    required Directory root,
    required String key,
    required GameRuntime runtime,
    bool private = false,
    bool inMemory = false,
    String account = 'Player',
  }) async {
    final safe = serverOrigin(origin.toString());
    final namespace = sha256.convert(utf8.encode('$safe\n$account')).toString();
    final home = Directory(p.join(root.path, namespace));
    if (!inMemory) await home.create(recursive: true);
    final database = inMemory
        ? LibraryDatabase.memory()
        : LibraryDatabase(
            File(
              p.join(
                home.path,
                private ? 'vault_library.sqlite' : 'library.sqlite',
              ),
            ),
          );
    final jobs = inMemory
        ? WorkDatabase.memory()
        : WorkDatabase(File(p.join(home.path, 'work.sqlite')));
    try {
      final connection = LibraryConnection._(
        safe,
        home,
        runtime,
        database,
        jobs,
        await database.preferences(),
        _Token(key),
      );
      if (connection.online) {
        try {
          await connection.client.library.list(offset: 0);
        } on Object {
          connection._token.key = '';
          connection.client.close();
          rethrow;
        }
      }
      return connection;
    } catch (_) {
      await database.close();
      await jobs.close();
      rethrow;
    }
  }

  Future<T> track<T>(Future<T> Function() operation) async {
    if (closed) throw StateError('Disconnected');
    final completer = Completer<void>();
    _pending.add(completer.future);
    try {
      return await operation();
    } finally {
      _pending.remove(completer.future);
      completer.complete();
    }
  }

  Future<T> exclusive<T>(int id, Future<T> Function() operation) async {
    if (!_exclusive.add(id)) throw StateError('Game in use');
    try {
      return await track(operation);
    } finally {
      _exclusive.remove(id);
    }
  }

  bool busy(int id) => _exclusive.contains(id);

  final _leases = <String, ({int entry, String host})>{};
  void rememberLease(String lease, int entry, String host) {
    _leases[lease] = (entry: entry, host: host);
  }

  Future<void> detach(String lease) async {
    final session = _leases.remove(lease);
    if (session == null) return;
    try {
      await client.play
          .control(session.host, session.entry, 'detach:$lease')
          .timeout(const Duration(seconds: 3));
    } on Object {
      // The host expires a lost connection even if the client is offline.
    }
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    closed = true;
    await Future.wait(_leases.keys.toList().map(detach));
    _token.key = '';
    client.close();
    await runtime.stopAll();
    await Future.wait(_pending.toList());
    await database.close();
    await jobs.close();
  }
}
