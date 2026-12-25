import 'dart:async';
import 'dart:io';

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
import 'profile_location.dart';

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
    this.client,
    this.trustedMount,
    this.verifyStorage,
    this.verifyCleanup,
  ) {
    if (_token.key.isEmpty) artwork.close();
    final direct = origin.scheme == 'http' && origin.port == 8080;
    installer = GameInstaller(
      root: Directory(p.join(home.path, 'games')),
      trustedMount: trustedMount,
      verifyStorage: verifyStorage,
      verifyCleanup: verifyCleanup,
      webBase: direct ? origin.replace(port: 8082) : origin,
      authorization: () async =>
          await _token.authHeaderValue ?? (throw StateError('Disconnected')),
    );
    // Starting or stopping a hosted game can include a full save transfer.
    // Keep the normal UI and lock-time detach deadlines independent.
    controlClient = _rpc(origin, _token, const Duration(seconds: 130));
  }
  final Uri origin;
  final Directory home;
  final Directory? trustedMount;
  final Future<void> Function()? verifyStorage;
  final Future<void> Function()? verifyCleanup;
  final GameRuntime runtime;
  final LibraryDatabase database;
  final WorkDatabase jobs;
  final Preferences preferences;
  final _Token _token;
  final Client client;
  late final Client controlClient;
  late final GameInstaller installer;
  final artwork = ArtworkClient();
  bool closed = false;
  bool get online => !closed && _token.key.isNotEmpty;
  final _pending = <Future<void>>{};
  final _exclusive = <int>{};

  static Client _rpc(Uri origin, _Token token, Duration timeout) {
    final direct = origin.scheme == 'http' && origin.port == 8080;
    return Client(
      (direct ? origin : origin.resolve('api/rpc/')).toString(),
      connectionTimeout: timeout,
      httpClientOverride: _Client(token),
    )..authKeyProvider = token;
  }

  static Future<LibraryConnection> open({
    required Uri origin,
    required Directory root,
    required String key,
    required GameRuntime runtime,
    bool private = false,
    bool inMemory = false,
    String account = 'Player',
    ConnectionAttempt? attempt,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
  }) async {
    attempt?._check();
    final safe = serverOrigin(origin.toString());
    final token = _Token(key);
    final client = _rpc(safe, token, const Duration(seconds: 20));
    final location = ProfileLocation(
      root,
      safe,
      account,
      private: private,
      verifyStorage: verifyStorage,
      verifyCleanup: verifyCleanup,
    );
    LibraryDatabase? database;
    WorkDatabase? jobs;
    LibraryConnection? connection;
    attempt?._abort = client.close;
    try {
      // Authenticate before touching any cached title, save or queued work.
      final owner = key.isEmpty ? null : await client.library.profile();
      attempt?._check();
      await verifyStorage?.call();
      attempt?._check();
      final home = await location.resolve(owner, inMemory: inMemory);
      await verifyStorage?.call();
      attempt?._check();
      database = inMemory
          ? LibraryDatabase.memory()
          : LibraryDatabase(
              File(
                p.join(
                  home.path,
                  private ? 'vault_library.sqlite' : 'library.sqlite',
                ),
              ),
            );
      jobs = inMemory
          ? WorkDatabase.memory()
          : WorkDatabase(File(p.join(home.path, 'work.sqlite')));
      connection = LibraryConnection._(
        safe,
        home,
        runtime,
        database,
        jobs,
        await database.preferences(),
        token,
        client,
        private && !inMemory ? root : null,
        verifyStorage,
        verifyCleanup,
      );
      attempt?._abort = connection._closeClients;
      attempt?._check();
      await verifyStorage?.call();
      attempt?._check();
      if (private && !inMemory && !runtime.locked) {
        runtime.usePrivateProfile(home);
      }
      if (owner != null && !inMemory) {
        await location.remember(owner, () => attempt?._check());
      }
      attempt?._check();
      return connection;
    } catch (_) {
      if (connection == null) {
        token.key = '';
        client.close();
      } else {
        connection._closeClients();
      }
      await Future.wait([
        if (database != null) database.close(),
        if (jobs != null) jobs.close(),
      ]);
      rethrow;
    } finally {
      attempt?._abort = null;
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
