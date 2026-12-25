import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/home.dart';
import 'core/art.dart';
import 'core/foreground_cover.dart';
import 'features/connections/connection_controller.dart';
import 'features/connections/connection_view.dart';
import 'features/launcher/runtime.dart';
import 'features/vault/storage.dart' show DesktopVaultStorage;
import 'features/vault/vault.dart';
import 'i18n/strings.g.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocaleSettings.useDeviceLocale();
  // Desktop release embedders expose shader filters without Flutter GPU.
  if (!useFallbackGlass) await LiquidGlass.precache();
  final support = await getApplicationSupportDirectory();
  runApp(TranslationProvider(child: VNVault(support: support)));
}

class VNVault extends StatefulWidget {
  const VNVault({
    required this.support,
    this.storage,
    this.startupCheck,
    super.key,
  });
  final Directory support;
  final VaultStorage? storage;
  final Future<bool> Function()? startupCheck;

  static Map<ShortcutActivator, Intent> get shortcuts => {
    ...WidgetsApp.defaultShortcuts,
    const SingleActivator(LogicalKeyboardKey.gameButtonA):
        const ActivateIntent(),
    const SingleActivator(LogicalKeyboardKey.gameButtonB):
        const DismissIntent(),
  };

  @override
  State<VNVault> createState() => _VNVaultState();
}

enum _Startup { checking, blocked, ready }

class _VNVaultState extends State<VNVault> {
  final _privateRuntime = GameRuntime(private: true);
  LibraryConnection? _standard;
  ConnectionAttempt? _standardAttempt;
  Future<void>? _standardOpening;
  bool _exiting = false;
  LibraryConnection? _unlocked;
  late final _vault = VaultController(
    runtime: _privateRuntime,
    onBeforeUnmount: _closePrivate,
    storage: widget.storage,
  );
  bool _showUnlock = false;
  Future<void>? _opening;
  ConnectionAttempt? _attempt;
  static const _profileChannel = MethodChannel('dev.vnvault/profile');
  ForegroundCover? _foreground;
  int _epoch = 0;
  int _taps = 0;
  Duration _lastTap = Duration.zero;
  Uri? _iosOrigin;
  File get _last => File(p.join(widget.support.path, 'last-server'));
  _Startup _startup = _Startup.ready;

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) _foreground = ForegroundCover(_conceal);
    _vault.addListener(_changed);
    if (GameRuntime.supported &&
        (_vault.usesDesktopStorage || widget.startupCheck != null)) {
      _startup = _Startup.checking;
      unawaited(_checkStartup());
    }
  }

  Future<void> _checkStartup() async {
    var ready = false;
    try {
      final check = widget.startupCheck ?? DesktopVaultStorage.startupReady;
      ready = await check().timeout(const Duration(seconds: 5));
    } on Object {
      // Never include system paths or storage diagnostics on this screen.
    }
    if (mounted) {
      setState(() => _startup = ready ? _Startup.ready : _Startup.blocked);
    }
  }

  void _retryStartup() {
    if (_startup != _Startup.blocked) return;
    setState(() => _startup = _Startup.checking);
    unawaited(_checkStartup());
  }

  void _changed() {
    if (_vault.cleanupRequired) _showUnlock = false;
    if (mounted) setState(() {});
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

  void _showUnlockForm() {
    if (_exiting || _startup != _Startup.ready) return;
    _cancelStandard();
    setState(() => _showUnlock = true);
  }

  Future<void> _connect(Uri origin, String key, String profile) async {
    if (!mounted ||
        _exiting ||
        _startup != _Startup.ready ||
        _showUnlock ||
        _standard != null ||
        _unlocked != null ||
        _vault.cleanupRequired) {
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
        root: widget.support,
        key: key,
        account: profile,
        runtime: GameRuntime(),
        attempt: attempt,
      );
      if (!mounted || _standardAttempt != attempt) return;
      // There must be no await between checking the form, adopting the
      // connection and handing responsibility for close() to the app.
      final connection = pending;
      setState(() => _standard = connection);
      pending = null;
      try {
        await _last.writeAsString('$origin\n$profile');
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

  Future<void> _exit() async {
    _exiting = true;
    try {
      await _closeStandard();
    } on Object {
      _exiting = false;
      rethrow;
    }
  }

  Future<void> _unlock(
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
        root: widget.support,
        key: token,
        runtime: _privateRuntime,
        private: true,
        inMemory: true,
        attempt: attempt,
      );
      try {
        if (!_showUnlock || epoch != _epoch || !mounted) return;
        if (_iosOrigin == null) {
          await _profileChannel.invokeMethod<void>(
            'create',
            address.toString(),
          );
        }
        if (!_showUnlock || epoch != _epoch || !mounted) return;
        setState(() {
          _unlocked = connection;
          _showUnlock = false;
          _iosOrigin = null;
        });
      } finally {
        if (_unlocked != connection) await connection.close();
      }
      return;
    }
    final session = await switch (action) {
      UnlockAction.initialize => _vault.initialize(
        passphrase,
        server: origin!,
        token: token,
      ),
      UnlockAction.connect => _vault.unlock(passphrase, token: token),
      UnlockAction.offline => _vault.unlockOffline(passphrase),
      UnlockAction.changeServer => _vault.unlock(
        passphrase,
        token: token,
        newServer: origin!,
      ),
    };
    if (_vault.session != session) return;
    try {
      await (_opening =
          LibraryConnection.open(
            origin: session.server,
            root: session.root,
            key: session.token,
            runtime: _privateRuntime,
            private: true,
            attempt: attempt,
            verifyStorage: () => _vault.requireStorage(session),
            verifyCleanup: () => _vault.requireCleanupStorage(session),
          ).then((connection) async {
            _unlocked = connection;
            if (action == UnlockAction.initialize ||
                action == UnlockAction.changeServer) {
              await _vault.saveServer(session);
            }
          }));
    } on Object {
      _opening = null;
      await _lock();
      rethrow;
    } finally {
      _opening = null;
    }
    if (mounted && _vault.session == session) {
      setState(() => _showUnlock = false);
    }
  }

  Future<void> _disconnect() async {
    if (Platform.isIOS && _unlocked != null) {
      _conceal();
    } else if (_vault.session != null) {
      await _lock();
    } else {
      final old = _standard;
      await _closeStandard();
      if (mounted && _standard == old) setState(() => _standard = null);
    }
  }

  Future<void> _lock() async {
    try {
      await _vault.lock();
    } on Object {
      // The controller keeps the retry screen active until release succeeds.
    }
  }

  Future<bool> _configured() async {
    if (!Platform.isIOS) return _vault.configured();
    final epoch = _epoch;
    final address = await _profileChannel.invokeMethod<String>('read');
    if (!mounted || epoch != _epoch || !_showUnlock) {
      throw StateError('Cancelled');
    }
    _iosOrigin = address == null ? null : serverOrigin(address);
    return _iosOrigin != null;
  }

  void _conceal() {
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
    if (mounted && (_showUnlock || Platform.isIOS)) {
      setState(() => _showUnlock = false);
    }
  }

  void _tap(PointerDownEvent event) {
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
      _conceal();
    } else {
      _showUnlockForm();
    }
  }

  @override
  void dispose() {
    ++_epoch;
    _foreground?.dispose();
    _attempt?.cancel();
    if (Platform.isIOS) unawaited(_unlocked?.close());
    _vault.removeListener(_changed);
    unawaited(_exit());
    unawaited(
      _vault.lock().catchError((Object _) {}).whenComplete(_vault.dispose),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cleanup = _vault.cleanupRequired;
    final current = cleanup
        ? null
        : Platform.isIOS
        ? (_unlocked ?? _standard)
        : (_vault.session != null ? _unlocked : _standard);
    final unlock = _showUnlock && _unlocked == null;
    final body = _startup != _Startup.ready
        ? _SessionNotice(
            message: _startup == _Startup.blocked
                ? context.t.sessionInUse
                : null,
            retry: _startup == _Startup.blocked ? _retryStartup : null,
          )
        : cleanup
        ? _SessionNotice(
            message: _vault.closing
                ? context.t.sessionClosing
                : context.t.sessionCleanupFailed,
            retry: _vault.closing ? null : _lock,
          )
        : unlock
        ? UnlockForm(
            configured: _configured,
            onUnlock: _unlock,
            onCancel: _conceal,
          )
        : current == null
        ? ConnectForm(last: _last, onConnect: _connect)
        : Home(onDisconnect: _disconnect);
    final nav = MaterialApp(
      key: ObjectKey(
        cleanup
            ? _vault
            : unlock
            ? this
            : current,
      ),
      title: 'VNVault',
      shortcuts: VNVault.shortcuts,
      debugShowCheckedModeBanner: false,
      locale: TranslationProvider.of(context).flutterLocale,
      supportedLocales: AppLocaleUtils.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: ink,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
          primary: accent,
          surface: const Color(0xff161d30),
        ),
        focusColor: const Color(0x8876ddbd),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      builder: (context, child) => GlassTheme(
        data: const GlassThemeData(accentColor: accent),
        child: child!,
      ),
      home: RouteGlass(child: body),
    );
    final scoped = current == null || unlock
        ? nav
        : ProviderScope(
            key: ObjectKey(current),
            overrides: [connectionProvider.overrideWithValue(current)],
            child: nav,
          );
    return VaultGuard(
      controller: _vault,
      onLock: _conceal,
      onExit: _exit,
      onUnlock: () {
        if ((widget.storage != null || VaultController.supported) &&
            _vault.session == null &&
            !_showUnlock) {
          _showUnlockForm();
        }
      },
      child: Platform.isIOS
          ? Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _tap,
              child: scoped,
            )
          : scoped,
    );
  }
}

class _SessionNotice extends StatelessWidget {
  const _SessionNotice({required this.message, required this.retry});

  final String? message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message case final text?) ...[
                  Text(text, textAlign: TextAlign.center),
                  const SizedBox(height: 20),
                ],
                if (retry == null)
                  const CircularProgressIndicator()
                else
                  FilledButton(
                    autofocus: true,
                    onPressed: retry,
                    child: Text(context.t.retry),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
