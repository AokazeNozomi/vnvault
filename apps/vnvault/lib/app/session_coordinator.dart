import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../features/connections/connection_controller.dart';
import '../features/connections/connection_view.dart' show UnlockAction;
import '../features/launcher/runtime.dart';
import '../features/vault/storage.dart' show DesktopVaultStorage;
import '../features/vault/vault.dart';

enum StartupStatus { checking, blocked, ready }

class SessionCoordinator extends ChangeNotifier {
  SessionCoordinator({required this.support, this.storage, this.startupCheck}) {
    vault.addListener(_changed);
    if (GameRuntime.supported &&
        (vault.usesDesktopStorage || startupCheck != null)) {
      _startup = StartupStatus.checking;
      unawaited(checkStartup());
    }
  }

  final Directory support;
  final VaultStorage? storage;
  final Future<bool> Function()? startupCheck;

  final _privateRuntime = GameRuntime(private: true);
  LibraryConnection? _standard;
  ConnectionAttempt? _standardAttempt;
  Future<void>? _standardOpening;
  bool _exiting = false;
  LibraryConnection? _unlocked;
  late final VaultController vault = VaultController(
    runtime: _privateRuntime,
    onBeforeUnmount: _closePrivate,
    storage: storage,
  );
  bool _showUnlock = false;
  Future<void>? _opening;
  ConnectionAttempt? _attempt;
  static const _profileChannel = MethodChannel('dev.vnvault/profile');
  int _epoch = 0;
  int _taps = 0;
  Duration _lastTap = Duration.zero;
  Uri? _iosOrigin;
  StartupStatus _startup = StartupStatus.ready;
  bool _disposed = false;

  LibraryConnection? get standard => _standard;
  LibraryConnection? get unlocked => _unlocked;
  StartupStatus get startup => _startup;
  bool get showUnlock => _showUnlock;
  bool get cleanupRequired => vault.cleanupRequired;
  File get lastServerFile => File(p.join(support.path, 'last-server'));

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> checkStartup() async {
    var ready = false;
    try {
      final check = startupCheck ?? DesktopVaultStorage.startupReady;
      ready = await check().timeout(const Duration(seconds: 5));
    } on Object {
      // Never include system paths or storage diagnostics on this screen.
    }
    if (!_disposed) {
      _startup = ready ? StartupStatus.ready : StartupStatus.blocked;
      _notify();
    }
  }

  void retryStartup() {
    if (_startup != StartupStatus.blocked) return;
    _startup = StartupStatus.checking;
    _notify();
    unawaited(checkStartup());
  }

  void _changed() {
    if (vault.cleanupRequired) _showUnlock = false;
    _notify();
  }

  Future<void> _closePrivate() async {
    _attempt?.cancel();
    if (_opening case final opening?) {
      try {
        await opening;
      } on Object {
        // A failed or cancelled connection releases its own resources.
      }
    }
    // Retain the handle on failure so a retry must finish closing it.
    await _unlocked?.close();
    _unlocked = null;
  }

  void _cancelStandard() {
    final attempt = _standardAttempt;
    _standardAttempt = null;
    attempt?.cancel();
  }

  void showUnlockForm() {
    if (_exiting || _startup != StartupStatus.ready) return;
    _cancelStandard();
    _showUnlock = true;
    _notify();
  }

  Future<void> connectStandard(Uri origin, String key, String profile) async {
    if (_disposed ||
        _exiting ||
        _startup != StartupStatus.ready ||
        _showUnlock ||
        _standard != null ||
        _unlocked != null ||
        vault.cleanupRequired) {
      return;
    }
    _cancelStandard();
    final attempt = _standardAttempt = ConnectionAttempt();
    // A replacement form can submit before cancellation finishes. Serialize
    // database cleanup and last-server writes, even when the login failed.
    final previous = _standardOpening;
    final done = Completer<void>();
    _standardOpening = done.future;
    LibraryConnection? pending;
    try {
      if (previous != null) await previous;
      if (_standardAttempt != attempt) return;
      pending = await LibraryConnection.open(
        origin: origin,
        root: support,
        key: key,
        account: profile,
        runtime: GameRuntime(),
        attempt: attempt,
      );
      if (_disposed || _standardAttempt != attempt) return;
      // There must be no await between checking the form, adopting the
      // connection and handing responsibility for close() to the app.
      final connection = pending;
      _standard = connection;
      pending = null;
      _notify();
      try {
        await lastServerFile.writeAsString('$origin\n$profile');
      } on FileSystemException {
        // Read-only profiles may still stream.
      }
    } finally {
      if (_standardAttempt == attempt) _standardAttempt = null;
      try {
        await pending?.close();
      } finally {
        if (_standardOpening == done.future) _standardOpening = null;
        done.complete();
      }
    }
  }

  Future<void> _closeStandard() async {
    _cancelStandard();
    await Future.wait<void>([?_standardOpening, ?_standard?.close()]);
  }

  Future<void> exit() async {
    _exiting = true;
    try {
      await _closeStandard();
    } on Object {
      _exiting = false;
      rethrow;
    }
  }

  Future<void> unlock(
    UnlockAction action,
    Uri? origin,
    String token,
    String passphrase,
  ) async {
    final attempt = _attempt = ConnectionAttempt();
    if (Platform.isIOS) {
      if (token.isEmpty ||
          action == UnlockAction.offline ||
          action == UnlockAction.changeServer) {
        throw const FormatException();
      }
      final epoch = _epoch;
      final address = _iosOrigin ?? origin;
      if (address == null || address.scheme != 'https') {
        throw const FormatException();
      }
      final connection = await LibraryConnection.open(
        origin: address,
        root: support,
        key: token,
        runtime: _privateRuntime,
        private: true,
        inMemory: true,
        attempt: attempt,
      );
      try {
        if (!_showUnlock || epoch != _epoch || _disposed) return;
        if (_iosOrigin == null) {
          await _profileChannel.invokeMethod<void>(
            'create',
            address.toString(),
          );
        }
        if (!_showUnlock || epoch != _epoch || _disposed) return;
        _unlocked = connection;
        _showUnlock = false;
        _iosOrigin = null;
        _notify();
      } finally {
        if (_unlocked != connection) await connection.close();
      }
      return;
    }
    final session = await switch (action) {
      UnlockAction.initialize => vault.initialize(
        passphrase,
        server: origin!,
        token: token,
      ),
      UnlockAction.connect => vault.unlock(passphrase, token: token),
      UnlockAction.offline => vault.unlockOffline(passphrase),
      UnlockAction.changeServer => vault.unlock(
        passphrase,
        token: token,
        newServer: origin!,
      ),
    };
    if (vault.session != session) return;
    try {
      await (_opening =
          LibraryConnection.open(
            origin: session.server,
            root: session.root,
            key: session.token,
            runtime: _privateRuntime,
            private: true,
            attempt: attempt,
            verifyStorage: () => vault.requireStorage(session),
            verifyCleanup: () => vault.requireCleanupStorage(session),
          ).then((connection) async {
            _unlocked = connection;
            if (action == UnlockAction.initialize ||
                action == UnlockAction.changeServer) {
              await vault.saveServer(session);
            }
          }));
    } on Object {
      _opening = null;
      await lock();
      rethrow;
    } finally {
      _opening = null;
    }
    if (!_disposed && vault.session == session) {
      _showUnlock = false;
      _notify();
    }
  }

  Future<void> disconnect() async {
    if (Platform.isIOS && _unlocked != null) {
      conceal();
    } else if (vault.session != null) {
      await lock();
    } else {
      final old = _standard;
      await _closeStandard();
      if (!_disposed && _standard == old) {
        _standard = null;
        _notify();
      }
    }
  }

  Future<void> lock() async {
    try {
      await vault.lock();
    } on Object {
      // The controller keeps the retry screen active until release succeeds.
    }
  }

  Future<bool> configured() async {
    if (!Platform.isIOS) return vault.configured();
    final epoch = _epoch;
    final address = await _profileChannel.invokeMethod<String>('read');
    if (_disposed || epoch != _epoch || !_showUnlock) {
      throw StateError('Cancelled');
    }
    _iosOrigin = address == null ? null : serverOrigin(address);
    return _iosOrigin != null;
  }

  void conceal() {
    ++_epoch;
    _taps = 0;
    _attempt?.cancel();
    _iosOrigin = null;
    if (Platform.isIOS && _unlocked != null) {
      final previous = _unlocked!;
      _unlocked = null;
      unawaited(previous.close());
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    }
    if (!_disposed && (_showUnlock || Platform.isIOS)) {
      _showUnlock = false;
      _notify();
    }
  }

  void handleSecretTap(PointerDownEvent event) {
    if (event.position.dx > 104 ||
        event.position.dy > 108 ||
        event.timeStamp - _lastTap > const Duration(milliseconds: 550)) {
      _taps = 0;
    }
    if (event.position.dx > 104 || event.position.dy > 108) return;
    _lastTap = event.timeStamp;
    if (++_taps < 6) return;
    _taps = 0;
    if (_unlocked != null || _showUnlock) {
      conceal();
    } else {
      showUnlockForm();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_epoch;
    _attempt?.cancel();
    if (Platform.isIOS) unawaited(_unlocked?.close());
    vault.removeListener(_changed);
    unawaited(exit());
    unawaited(
      vault.lock().catchError((Object _) {}).whenComplete(vault.dispose),
    );
    super.dispose();
  }
}
