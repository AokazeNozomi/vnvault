import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/origins.dart';
import '../../core/preferences.dart';
import '../launcher/runtime.dart';
import 'artwork_client.dart';
import 'profile_location.dart';

part 'connection_controller.g.dart';

@Riverpod(keepAlive: true)
LibraryConnection connection(Ref ref) => throw StateError('No server selected');

typedef ConnectionStoreSetup = Future<Preferences> Function(
  Directory home, {
  required bool private,
  required bool inMemory,
  required void Function(Future<void> Function() close) registerCleanup,
});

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
    this.preferences,
    this._token,
    this.client,
    this.trustedMount,
    this.verifyStorage,
    this.verifyCleanup, {
    required this.private,
    required this.inMemory,
    List<Future<void> Function()> cleanups = const [],
  }) {
    _cleanups.addAll(cleanups);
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
    // Starting or stopping a hosted game can include a full save transfer, and
    // generating a build manifest for multi-GB games can exceed 20s on a cold cache.
    // Keep the normal UI and lock-time detach deadlines independent.
    controlClient = _rpc(origin, _token, const Duration(minutes: 5));
  }

  final Uri origin;
  final Directory home;
  final bool private;
  final bool inMemory;
  final Directory? trustedMount;
  final Future<void> Function()? verifyStorage;
  final Future<void> Function()? verifyCleanup;
  final GameRuntime runtime;
  Preferences preferences;
  final _Token _token;
  final Client client;
  late final Client controlClient;
  late final GameInstaller installer;
  final artwork = ArtworkClient();
  bool closed = false;
  bool get online => !closed && _token.key.isNotEmpty;
  final _pending = <Future<void>>{};
  final _exclusive = <int>{};
  final _cleanups = <Future<void> Function()>[];
  final _completedCleanups = <int>{};

  void registerCleanup(Future<void> Function() close) {
    _cleanups.add(close);
  }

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
    ConnectionStoreSetup? prepareStores,
  }) async {
    attempt?._check();
    final safe = parseServerOrigin(origin.toString());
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
    final cleanups = <Future<void> Function()>[];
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
      final preferences = prepareStores == null
          ? const Preferences()
          : await prepareStores(
              home,
              private: private,
              inMemory: inMemory,
              registerCleanup: cleanups.add,
            );
      connection = LibraryConnection._(
        safe,
        home,
        runtime,
        preferences,
        token,
        client,
        private && !inMemory ? root : null,
        verifyStorage,
        verifyCleanup,
        private: private,
        inMemory: inMemory,
        cleanups: cleanups,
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
        await Future.wait(cleanups.map((close) => close()));
      } else {
        connection._closeClients();
        await connection._runCleanups();
      }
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
  bool _clientsClosed = false;
  void _closeClients() {
    if (_clientsClosed) return;
    if (!closed) artwork.close();
    _token.key = '';
    controlClient.close();
    client.close();
    _clientsClosed = true;
  }

  Future<void> _runCleanups() async {
    for (var i = 0; i < _cleanups.length; i++) {
      if (_completedCleanups.contains(i)) continue;
      await _cleanups[i]();
      _completedCleanups.add(i);
    }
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
    await _runCleanups();
  }
}
