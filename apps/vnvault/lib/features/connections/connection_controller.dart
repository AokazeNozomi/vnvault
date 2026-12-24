import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/vnvault_client.dart';
import 'package:vnvault_client/installer.dart';

import '../../core/artwork_client.dart';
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
  _Client(this._token);
  final _Token _token;
  final _inner = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    // Offline access is local-only even if a view forgets its online check.
    if (_token.key.isEmpty) return Future.error(StateError('Offline'));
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

/// An unlock can be cancelled during database setup or credential validation.
/// Keep its network client reachable until ownership passes to the session.
class ConnectionAttempt {
  bool _cancelled = false;
  void Function()? _abort;

  void cancel() {
    _cancelled = true;
    _abort?.call();
  }

  void _check() {
    if (_cancelled) throw StateError('Connection cancelled');
  }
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
    if (_token.key.isEmpty) artwork.close();
    final direct = origin.scheme == 'http' && origin.port == 8080;
    final rpc = direct ? origin : origin.resolve('api/rpc/');
    client = Client(
      rpc.toString(),
      connectionTimeout: const Duration(seconds: 20),
      httpClientOverride: _Client(_token),
    )..authKeyProvider = _token;
    // Starting or stopping a hosted game can include a full save transfer.
    // Keep the normal UI and lock-time detach deadlines independent.
    controlClient = Client(
      rpc.toString(),
      connectionTimeout: const Duration(seconds: 130),
      httpClientOverride: _Client(_token),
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
  late final Client controlClient;
  late final GameInstaller installer;
  final artwork = ArtworkClient();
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
    ConnectionAttempt? attempt,
  }) async {
    attempt?._check();
    final safe = serverOrigin(origin.toString());
    final namespace = sha256.convert(utf8.encode('$safe\n$account')).toString();
    final home = Directory(p.join(root.path, namespace));
    if (!inMemory) {
      await home.create(recursive: !private);
      if (private) {
        if (await FileSystemEntity.type(home.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw StateError('Unsafe profile directory');
        }
        for (final name in ['vault_library.sqlite', 'work.sqlite']) {
          for (final suffix in ['', '-journal', '-shm', '-wal']) {
            final type = await FileSystemEntity.type(
              p.join(home.path, '$name$suffix'),
              followLinks: false,
            );
            if (type != FileSystemEntityType.notFound &&
                type != FileSystemEntityType.file) {
              throw StateError('Unsafe profile file');
            }
          }
        }
      }
    }
    attempt?._check();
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
      attempt?._abort = connection._closeClients;
      try {
        attempt?._check();
        if (connection.online) {
          await connection.client.library.list(offset: 0);
        }
        attempt?._check();
        return connection;
      } catch (_) {
        connection._closeClients();
        rethrow;
      } finally {
        attempt?._abort = null;
      }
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
  bool _libraryClosed = false;
  bool _clientsClosed = false;
  void _closeClients() {
    if (_clientsClosed) return;
    if (!closed) artwork.close();
    _token.key = '';
    controlClient.close();
    client.close();
    _clientsClosed = true;
  }

  Future<void> close() =>
      _closing ??= _close().onError((Object error, StackTrace trace) {
        // Reject any new work, but permit an explicit cleanup retry.
        _closing = null;
        Error.throwWithStackTrace(error, trace);
      });
  Future<void> _close() async {
    if (!closed) artwork.close();
    closed = true;
    await Future.wait(_leases.keys.toList().map(detach));
    _closeClients();
    await runtime.stopAll();
    await Future.wait(_pending.toList());
    if (!_libraryClosed) {
      await database.close();
      _libraryClosed = true;
    }
    await jobs.close();
  }
}
