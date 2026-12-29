import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:path/path.dart' as p;

import '../core/local_workspace_database.dart';
import '../core/platform.dart';
import '../core/preferences.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/session_token_store.dart';
import '../features/connections/connection_controller.dart';
import '../features/launcher/launcher_controller.dart';
import '../features/launcher/runtime.dart';
import '../features/library/library_repository.dart';
import '../features/vault/unlock_view.dart';
import '../features/vault/vault_controller.dart';
import '../features/vault/vault_storage_io.dart' show DesktopVaultStorage;
import '../features/work/work_repository.dart';
import '../ui/art.dart' show clearImageCache;
import 'ios_vault_session.dart';
import 'secret_corner_tap.dart';

enum StartupStatus { checking, blocked, ready }

sealed class SessionScreen {
  const SessionScreen();
}

final class StartupScreen extends SessionScreen {
  const StartupScreen({required this.blocked});
  final bool blocked;
}

final class CleanupScreen extends SessionScreen {
  const CleanupScreen({required this.closing});
  final bool closing;
}

final class UnlockScreen extends SessionScreen {
  const UnlockScreen();
}

/// Local-first native shell screen backed by `LocalWorkspaceDatabase` with no
/// startup sign-in wall. A server session attaches seamlessly in the background
/// once restored or paired.
final class LocalOnlyScreen extends SessionScreen {
  const LocalOnlyScreen();
}

final class ActiveSession extends SessionScreen {
  const ActiveSession(this.session);
  final LibrarySession session;
}

final class LibrarySession {
  const LibrarySession({
    required this.connection,
    required this.runtime,
    required this.database,
    required this.jobs,
  });

  final LibraryConnection connection;
  final GameRuntime runtime;
  final LibraryDatabase database;
  final WorkDatabase jobs;

  Future<List<String>> extraSaveFiles(
    int id,
    Directory release,
    String executable,
  ) => Launcher.extraSaveFiles(
    connection,
    runtime,
    database,
    id,
    release,
    executable,
  );
}

Future<LibrarySession> openLibrarySession({
  required Uri origin,
  required Directory root,
  required String key,
  required GameRuntime runtime,
  bool private = false,
  bool inMemory = false,
  String account = 'Player',
  Preferences? initialPreferences,
  ConnectionAttempt? attempt,
  Future<void> Function()? verifyStorage,
  Future<void> Function()? verifyCleanup,
}) async {
  LibraryDatabase? database;
  WorkDatabase? jobs;
  final connection = await LibraryConnection.open(
    origin: origin,
    root: root,
    key: key,
    private: private,
    inMemory: inMemory,
    account: account,
    attempt: attempt,
    verifyStorage: verifyStorage,
    verifyCleanup: verifyCleanup,
    preparePrivateProfile: (home) async {
      if (!runtime.locked) await runtime.usePrivateProfile(home);
    },
    stopRuntime: runtime.stopAll,
    prepareStores:
        (
          home, {
          required private,
          required inMemory,
          required registerCleanup,
        }) async {
          final libraryDb = database = LibraryDatabase.forHome(
            home,
            private: private,
            inMemory: inMemory,
          );
          registerCleanup(libraryDb.close);
          final workDb = jobs = WorkDatabase.forHome(home, inMemory: inMemory);
          registerCleanup(workDb.close);
          return (!private && initialPreferences != null)
              ? initialPreferences
              : libraryDb.preferences();
        },
  );
  return LibrarySession(
    connection: connection,
    runtime: runtime,
    database: database!,
    jobs: jobs!,
  );
}

class SessionCoordinator extends ChangeNotifier {
  SessionCoordinator({
    required this.support,
    this.storage,
    this.startupCheck,
    AuthController? auth,
    LocalWorkspaceDatabase? localWorkspace,
    bool? isIOS,
    this._autoRestore = true,
  }) : _isIOS = isIOS ?? Platform.isIOS,
       _ownsAuth = auth == null,
       _localWorkspace = localWorkspace,
       _ownsLocalWorkspace = localWorkspace == null {
    this.auth =
        auth ??
        AuthController(
          tokenStore: createSessionTokenStore(support.path),
          webOverride: false,
        );
    this.auth.addListener(_onAuthChanged);
    vault.addListener(_changed);
    unawaited(_restoreLastServer());
    if (!_isIOS &&
        isDesktop &&
        (vault.usesDesktopStorage || startupCheck != null)) {
      _startup = StartupStatus.checking;
      unawaited(checkStartup());
    } else if (_autoRestore) {
      unawaited(_restoreAuthInBackground());
    }
  }

  final Directory support;
  final VaultStorage? storage;
  final Future<bool> Function()? startupCheck;
  final bool _isIOS;
  final bool _ownsAuth;
  final bool _autoRestore;
  final bool _ownsLocalWorkspace;

  late final AuthController auth;
  LocalWorkspaceDatabase? _localWorkspace;
  Preferences _localPreferences = const Preferences();
  bool _loadingLocalPrefs = false;
  final GameRuntime localRuntime = GameRuntime();
  String? _lastAttemptedAuthToken;

  final _privateRuntime = GameRuntime(private: true);
  final _iosVault = IosVaultSession();
  final _secretTap = SecretCornerTap();
  LibrarySession? _standard;
  ConnectionAttempt? _standardAttempt;
  Future<void>? _standardOpening;
  bool _exiting = false;
  LibrarySession? _unlocked;
  late final VaultController vault = VaultController(
    runtime: _privateRuntime,
    onBeforeUnmount: _closePrivate,
    onClearImages: clearImageCache,
    storage: storage,
  );
  bool _showUnlock = false;
  Future<void>? _opening;
  ConnectionAttempt? _attempt;
  String? _initialServer;
  String? _initialProfile;
  StartupStatus _startup = StartupStatus.ready;
  bool _disposed = false;
  bool _startedRestore = false;

  bool get usesForegroundCover => _isIOS;
  bool get usesSecretCornerTap => _isIOS;
  LibrarySession? get standardSession => _standard;
  LibrarySession? get unlockedSession => _unlocked;
  LibraryConnection? get unlocked => _unlocked?.connection;
  String? get initialServer => _initialServer;
  String? get initialProfile => _initialProfile;
  StartupStatus get startup => _startup;
  bool get showUnlock => _showUnlock;
  bool get cleanupRequired => vault.cleanupRequired;
  Preferences get localPreferences => _localPreferences;
  File get lastServerFile => File(p.join(support.path, 'last-server'));

  Future<Preferences> _ensureLocalPreferences() async {
    final prefs = await localWorkspace.preferences();
    if (!_disposed) _localPreferences = prefs;
    return prefs;
  }

  /// Opens `<support>/local/workspace.sqlite` lazily for non-vault standard
  /// usage. Never called inside Private Vault.
  LocalWorkspaceDatabase get localWorkspace {
    final existing = _localWorkspace;
    if (existing != null) return existing;
    final opened = _localWorkspace = LocalWorkspaceDatabase.forSupport(support);
    if (!_loadingLocalPrefs) {
      _loadingLocalPrefs = true;
      unawaited(
        opened.preferences().then(
          (prefs) {
            if (!_disposed) {
              _localPreferences = prefs;
              _notify();
            }
          },
          onError: (Object _) {},
        ),
      );
    }
    return opened;
  }

  SessionScreen get screen {
    if (_startup != StartupStatus.ready) {
      return StartupScreen(blocked: _startup == StartupStatus.blocked);
    }
    if (cleanupRequired) {
      return CleanupScreen(closing: vault.closing);
    }
    if (_showUnlock && unlocked == null) {
      return const UnlockScreen();
    }
    final active = _isIOS
        ? (_unlocked ?? _standard)
        : (vault.session != null ? _unlocked : _standard);
    if (active == null) {
      return const LocalOnlyScreen();
    }
    return ActiveSession(active);
  }

  Future<void> _restoreAuthInBackground() async {
    if (_startedRestore || _disposed || _exiting) return;
    _startedRestore = true;
    await auth.restoreSession();
  }

  void _onAuthChanged() {
    if (_disposed || _exiting) return;
    final state = auth.state;
    if (!state.isConnected) {
      _lastAttemptedAuthToken = null;
      return;
    }
    final origin = state.origin;
    final token = state.token;
    if (_startup != StartupStatus.ready ||
        _showUnlock ||
        _unlocked != null ||
        vault.session != null ||
        vault.cleanupRequired ||
        _standard != null ||
        origin == null ||
        token == null ||
        token.isEmpty ||
        _lastAttemptedAuthToken == token) {
      return;
    }
    _lastAttemptedAuthToken = token;
    final profile = state.capabilities?.userDisplayLabel?.trim();
    unawaited(
      connectStandard(
        origin,
        token,
        profile != null && profile.isNotEmpty ? profile : 'Player',
      ).catchError((Object _) {
        // Stay calmly in local-only mode if session attach fails.
      }),
    );
  }

  Future<void> _restoreLastServer() async {
    try {
      final lines = await lastServerFile.readAsLines();
      if (!_disposed && _initialServer == null && lines.isNotEmpty) {
        _initialServer = lines.first;
        if (lines.length > 1) _initialProfile = lines[1];
        _notify();
      }
    } on FileSystemException {
      // First use.
    }
  }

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
      if (ready && _autoRestore) {
        unawaited(_restoreAuthInBackground());
      }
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
    await _unlocked?.connection.close();
    _unlocked = null;
  }

  void _cancelStandard() {
    final attempt = _standardAttempt;
    _standardAttempt = null;
    attempt?.cancel();
  }

  void requestUnlock() {
    if (_disposed || vault.session != null || _showUnlock) return;
    if (storage != null) {
      showUnlockForm();
      return;
    }
    unawaited(() async {
      if (await VaultController.isSupported() &&
          !_disposed &&
          vault.session == null &&
          !_showUnlock) {
        showUnlockForm();
      }
    }());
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
    LibrarySession? pending;
    try {
      if (previous != null) await previous;
      if (_standardAttempt != attempt) return;
      final localPrefs = await _ensureLocalPreferences();
      if (_standardAttempt != attempt) return;
      pending = await openLibrarySession(
        origin: origin,
        root: support,
        key: key,
        account: profile,
        runtime: GameRuntime(),
        attempt: attempt,
        initialPreferences: localPrefs,
      );
      if (_disposed || _standardAttempt != attempt) return;
      // There must be no await between checking the form, adopting the
      // connection and handing responsibility for close() to the app.
      final session = pending;
      _standard = session;
      pending = null;
      _notify();
      try {
        await lastServerFile.writeAsString('$origin\n$profile');
        _initialServer = '$origin';
        _initialProfile = profile;
      } on FileSystemException {
        // Read-only profiles may still stream.
      }
    } finally {
      if (_standardAttempt == attempt) _standardAttempt = null;
      try {
        await pending?.connection.close();
      } finally {
        if (_standardOpening == done.future) _standardOpening = null;
        done.complete();
      }
    }
  }

  Future<void> _closeStandard() async {
    _cancelStandard();
    await Future.wait<void>([
      ?_standardOpening,
      ?_standard?.connection.close(),
    ]);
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
    _attempt?.cancel();
    final attempt = _attempt = ConnectionAttempt();
    if (_isIOS) {
      if (token.isEmpty ||
          action == UnlockAction.offline ||
          action == UnlockAction.changeServer) {
        throw const FormatException();
      }
      final epoch = _iosVault.epoch;
      final address = _iosVault.resolveOrigin(origin);
      final session = await openLibrarySession(
        origin: address,
        root: support,
        key: token,
        runtime: _privateRuntime,
        private: true,
        inMemory: true,
        attempt: attempt,
      );
      try {
        if (!_showUnlock || epoch != _iosVault.epoch || _disposed) return;
        await _iosVault.saveOriginIfNew(address);
        if (!_showUnlock || epoch != _iosVault.epoch || _disposed) return;
        _unlocked = session;
        _showUnlock = false;
        _iosVault.advanceEpoch();
        _notify();
      } finally {
        if (_unlocked != session) await session.connection.close();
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
          openLibrarySession(
            origin: session.server,
            root: session.root,
            key: session.token,
            runtime: _privateRuntime,
            private: true,
            attempt: attempt,
            verifyStorage: () => vault.requireStorage(session),
            verifyCleanup: () => vault.requireCleanupStorage(session),
          ).then((librarySession) async {
            _unlocked = librarySession;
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
    if (_isIOS && _unlocked != null) {
      conceal();
    } else if (vault.session != null) {
      await lock();
    } else {
      final old = _standard;
      await _closeStandard();
      if (auth.state.isConnected) {
        await auth.disconnect();
      }
      if (_localWorkspace != null && !_disposed) {
        await _ensureLocalPreferences();
      }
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
    if (!_isIOS) return vault.configured();
    return _iosVault.configured(isActive: () => !_disposed && _showUnlock);
  }

  void conceal() {
    _iosVault.advanceEpoch();
    _secretTap.reset();
    _attempt?.cancel();
    if (_isIOS && _unlocked != null) {
      final previous = _unlocked!;
      _unlocked = null;
      unawaited(previous.connection.close());
      clearImageCache();
    }
    if (!_disposed && (_showUnlock || _isIOS)) {
      _showUnlock = false;
      _notify();
    }
  }

  void handleSecretTap(PointerDownEvent event) {
    if (!_secretTap.record(event)) return;
    if (_unlocked != null || _showUnlock) {
      conceal();
    } else {
      showUnlockForm();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _iosVault.advanceEpoch();
    _attempt?.cancel();
    auth.removeListener(_onAuthChanged);
    if (_ownsAuth) auth.dispose();
    if (_ownsLocalWorkspace) {
      unawaited(_localWorkspace?.close());
    }
    if (_isIOS) unawaited(_unlocked?.connection.close());
    vault.removeListener(_changed);
    unawaited(exit().catchError((Object _) {}));
    unawaited(
      vault.lock().catchError((Object _) {}).whenComplete(vault.dispose),
    );
    super.dispose();
  }
}
