import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../launcher/runtime.dart';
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
  }) : _storage = storage ?? DesktopVaultStorage() {
    if (!runtime.private) {
      throw ArgumentError('Use a dedicated private runtime');
    }
  }
  final GameRuntime runtime;
  final Future<void> Function()? onBeforeUnmount;
  final VaultStorage _storage;
  static bool get supported => DesktopVaultStorage.available;
  VaultSession? _session;
  VaultSession? get session => _session;
  bool _disposed = false;
  bool _cleanupRequired = false;
  bool get cleanupRequired => _cleanupRequired;
  String? _failure;
  String? get failure => _failure;
  Future<VaultSession>? _opening;
  Future<void>? _closing;
  int _generation = 0;
  bool _closeResources = false;

  Future<bool> configured() => _storage.configured();

  Future<VaultSession> initialize(
    String passphrase, {
    required Uri server,
    required String token,
  }) => _open(passphrase, token, server);
  Future<VaultSession> unlock(String passphrase, {required String token}) =>
      _open(passphrase, token, null);

  Future<VaultSession> _open(
    String passphrase,
    String token,
    Uri? server,
  ) async {
    if (_disposed ||
        _opening != null ||
        _closing != null ||
        _cleanupRequired ||
        session != null) {
      throw StateError('Session unavailable');
    }
    if (token.isEmpty ||
        token.contains(RegExp(r'[\x00-\x20]')) ||
        passphrase.isEmpty ||
        (server != null && (passphrase.length < 12 || !_safe(server)))) {
      throw const FormatException('Invalid connection or passphrase');
    }
    _failure = null;
    try {
      return await (_opening = _mount(passphrase, token, server, _generation));
    } finally {
      _opening = null;
    }
  }

  static bool _safe(Uri server) =>
      (server.scheme == 'https' ||
          server.scheme == 'http' &&
              {'127.0.0.1', '::1', 'localhost'}.contains(server.host)) &&
      server.host.isNotEmpty &&
      server.userInfo.isEmpty &&
      !server.hasQuery &&
      !server.hasFragment;

  Future<VaultSession> _mount(
    String passphrase,
    String token,
    Uri? server,
    int generation,
  ) async {
    try {
      final root = await _storage.mount(passphrase, initialize: server != null);
      final config = File(p.join(root.path, 'connection.json'));
      if (server != null) {
        await config.create(exclusive: true);
        await config.writeAsString(
          jsonEncode({'server': server.toString()}),
          flush: true,
        );
      }
      if (await FileSystemEntity.type(config.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await config.length() > 4096) {
        throw const FormatException();
      }
      final parsed =
          jsonDecode(await config.readAsString()) as Map<String, dynamic>;
      final origin = Uri.parse(parsed['server'] as String);
      if (!_safe(origin) || generation != _generation || _disposed) {
        throw StateError('Unavailable');
      }
      runtime.enablePrivate(root);
      final created = VaultSession._(root, origin, token);
      _session = created;
      _closeResources = true;
      notifyListeners();
      return created;
    } catch (_) {
      _failure = 'Could not open session';
      try {
        await _storage.unmount();
      } catch (_) {
        _cleanupRequired = true;
        _failure = 'Storage release failed';
      }
      if (!_disposed) notifyListeners();
      throw StateError(_failure!);
    }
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
    _session?._token = '';
    _session = null;
    _cleanupRequired = true;
    if (!_disposed) notifyListeners();
    unawaited(_finishLock(completion));
    return completion.future;
  }

  Future<void> _finishLock(Completer<void> completion) async {
    try {
      try {
        await _opening;
      } on Object {
        /* cancelled or unsuccessful unlock */
      }
      await runtime.stopAll();
      if (_closeResources) {
        await onBeforeUnmount?.call();
        _closeResources = false;
      }
      final imageCache = PaintingBinding.instance.imageCache;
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
