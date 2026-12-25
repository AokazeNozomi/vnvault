import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../launcher/runtime.dart';
import 'sleep_watch.dart';
import 'storage.dart';

export 'guard.dart';
export 'storage.dart' show VaultStorage;

class VaultSession {
  VaultSession._(this.root, this.server, this._token);
  final Directory root;
  final Uri server;
  String _token;
  String get token => _token;
}

class VaultController extends ChangeNotifier {
  VaultController({
    required this.runtime,
    this.onBeforeUnmount,
    VaultStorage? storage,
    this._watchSleep,
  }) : _storage = storage ?? DesktopVaultStorage() {
    if (!runtime.private) {
      throw ArgumentError('Use a dedicated private runtime');
    }
  }
  final GameRuntime runtime;
  final Future<void> Function()? onBeforeUnmount;
  final VaultStorage _storage;
  final SleepWatch Function(VoidCallback lock)? _watchSleep;
  SleepWatch? _sleep;
  static bool get supported => DesktopVaultStorage.available;
  VaultSession? _session;
  VaultSession? get session => _session;
  bool get opening => _opening != null && !cleanupRequired;
  bool get closing => _closing != null;
  bool get usesDesktopStorage => _storage is DesktopVaultStorage;
  bool _disposed = false;
  bool _cleanupRequired = false;
  bool get cleanupRequired => _cleanupRequired;
  String? _failure;
  String? get failure => _failure;
  Future<VaultSession>? _opening;
  Future<void>? _closing;
  int _generation = 0;
  VaultSession? _draining;

  Future<bool> configured() => _storage.configured();

  /// Discard a late probe from a previous session. A disconnected drive
  /// or an unknown mount state must never leave the old library visible.
  Future<void> checkStorage() async {
    final active = session;
    final storage = _storage;
    if (active == null || storage is! VaultStorageMonitor) return;
    var attached = false;
    try {
      attached = await storage.attached().timeout(const Duration(seconds: 5));
    } on Object {
      // Fail closed if the mount table or directory cannot be inspected.
    }
    if (!attached && active == session) await lock();
  }

  Future<VaultSession> initialize(
    String passphrase, {
    required Uri server,
    required String token,
  }) => _open(passphrase, token, server, initialize: true);

  Future<VaultSession> unlock(
    String passphrase, {
    required String token,
    Uri? newServer,
  }) => _open(passphrase, token, newServer);

  /// Only an existing desktop volume can provide an offline library.
  Future<VaultSession> unlockOffline(String passphrase) =>
      _open(passphrase, '', null, offline: true);

  Future<VaultSession> _open(
    String passphrase,
    String token,
    Uri? server, {
    bool initialize = false,
    bool offline = false,
  }) async {
    if (_disposed ||
        _opening != null ||
        _closing != null ||
        _cleanupRequired ||
        session != null) {
      throw StateError('Session unavailable');
    }
    if ((offline && (!GameRuntime.supported || server != null || initialize)) ||
        token.isEmpty != offline ||
        token.contains(RegExp(r'[\x00-\x20]')) ||
        passphrase.isEmpty ||
        (initialize && passphrase.length < 12) ||
        (server != null && !_safe(server))) {
      throw const FormatException('Invalid connection or passphrase');
    }
    _failure = null;
    try {
      final opening = _opening = _mount(
        passphrase,
        token,
        server,
        _generation,
        initialize: initialize,
      );
      if (!_disposed) notifyListeners();
      return await opening;
    } finally {
      _opening = null;
      if (!_disposed) notifyListeners();
    }
  }

  static bool _safe(Uri server) =>
      (server.scheme == 'https' ||
          server.scheme == 'http' &&
              {'127.0.0.1', '::1', 'localhost'}.contains(server.host)) &&
      server.host.isNotEmpty &&
      server.userInfo.isEmpty &&
      !server.hasQuery &&
      !server.hasFragment &&
      utf8.encode(jsonEncode({'server': server.toString()})).length <= 4096;

  /// Authentication may have taken long enough for a removable volume to
  /// disappear. Recheck this exact session before opening any local files.
  Future<void> requireStorage(VaultSession active) =>
      _verifySession(active, cleanup: false);

  /// Roll back writes already in flight while lock waits for their owners.
  /// This permission expires before unmount, even if unmount needs a retry.
  Future<void> requireCleanupStorage(VaultSession active) =>
      _verifySession(active, cleanup: true);

  Future<void> _verifySession(
    VaultSession active, {
    required bool cleanup,
  }) async {
    void check() {
      if (!_disposed && _session == active) return;
      if (cleanup && _draining == active) return;
      throw StateError('Session unavailable');
    }

    check();
    final storage = _storage;
    if (storage is VaultStorageMonitor &&
        !await storage.attached().timeout(const Duration(seconds: 5))) {
      throw StateError('Storage unavailable');
    }
    check();
  }

  /// Persist only a verified address, after authentication. Keep the old
  /// address intact if the connection fails, the user locks or a write fails.
  Future<void> saveServer(VaultSession active) async {
    Future<void> checkSession() async {
      await requireStorage(active);
      if (_disposed || _session != active || active.token.isEmpty) {
        throw StateError('Session unavailable');
      }
    }

    await checkSession();
    final config = File(p.join(active.root.path, 'connection.json'));
    final temp = await active.root.createTemp('.address-');
    final file = File(p.join(temp.path, 'connection.json'));
    try {
      await checkSession();
      await file.writeAsString(
        jsonEncode({'server': active.server.toString()}),
        flush: true,
      );
      await checkSession();
      await file.rename(config.path);
    } finally {
      await requireCleanupStorage(active);
      if (await file.exists()) await file.delete();
      await temp.delete();
    }
  }

  Future<VaultSession> _mount(
    String passphrase,
    String token,
    Uri? server,
    int generation, {
    required bool initialize,
  }) async {
    try {
      final watch =
          _watchSleep ??
          (Platform.isLinux && usesDesktopStorage ? SleepWatch.system : null);
      if (watch != null) {
        final sleep = _sleep = watch(() {
          if (!_disposed && generation == _generation) {
            unawaited(lock().catchError((Object _) {}));
          }
        });
        if (!await sleep.ready || generation != _generation || _disposed) {
          throw StateError('Sleep monitoring unavailable');
        }
      }
      if (!initialize && !await _storage.configured()) {
        throw StateError('Storage unconfigured');
      }
      if (generation != _generation || _disposed) throw StateError('Cancelled');
      final root = await _storage.mount(passphrase, initialize: initialize);
      final config = File(p.join(root.path, 'connection.json'));
      final type = await FileSystemEntity.type(config.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          (initialize || type != FileSystemEntityType.file)) {
        throw const FormatException();
      }
      if (server == null) {
        if (type != FileSystemEntityType.file || await config.length() > 4096) {
          throw const FormatException();
        }
        final parsed =
            jsonDecode(await config.readAsString()) as Map<String, dynamic>;
        server = Uri.parse(parsed['server'] as String);
      }
      final origin = server;
      if (!_safe(origin) || generation != _generation || _disposed) {
        throw StateError('Unavailable');
      }
      runtime.enablePrivate(root);
      final created = VaultSession._(root, origin, token);
      _session = created;
      return created;
    } catch (_) {
      _stopSleepWatch();
      _failure = 'Could not open session';
      try {
        await _storage.unmount();
      } catch (_) {
        _cleanupRequired = true;
        _failure = 'Storage release failed';
      }
      throw StateError(_failure!);
    }
  }

  void _stopSleepWatch() {
    _sleep?.dispose();
    _sleep = null;
  }

  /// The UI and token disappear before awaiting outstanding I/O. Locking
  /// during authentication invalidates that attempt even if the tool succeeds.
  Future<void> lock() {
    final active = _closing;
    if (active != null) return active;
    if (_opening == null && _session == null && !_cleanupRequired) {
      return Future.value();
    }
    final completion = Completer<void>();
    _closing = completion.future;
    ++_generation;
    _stopSleepWatch();
    _session?._token = '';
    _draining ??= _session;
    _session = null;
    _cleanupRequired = true;
    if (!_disposed) notifyListeners();
    unawaited(_finishLock(completion));
    return completion.future;
  }

  Future<void> _finishLock(Completer<void> completion) async {
    try {
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.clear();
      imageCache.clearLiveImages();
      try {
        if (_opening case final opening?) await opening;
      } on Object {
        /* cancelled or unsuccessful unlock */
      }
      // Stop issuing new requests immediately, even when a game is stalled.
      // Both paths must complete before the filesystem can be released.
      await Future.wait([
        runtime.stopAll(),
        if (_draining != null && onBeforeUnmount != null) onBeforeUnmount!(),
      ]);
      _draining = null;
      imageCache.clear();
      imageCache.clearLiveImages();
      await _storage.unmount();
      _cleanupRequired = false;
      _failure = null;
      completion.complete();
    } catch (_) {
      _failure = 'Could not release storage. Retry lock.';
      completion.completeError(StateError(_failure!));
    } finally {
      _closing = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(lock().catchError((Object _) {}));
    super.dispose();
  }
}
