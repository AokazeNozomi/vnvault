import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/home.dart';
import 'core/art.dart';
import 'features/connections/connection_controller.dart';
import 'features/connections/connection_view.dart';
import 'features/launcher/runtime.dart';
import 'features/vault/vault.dart';
import 'i18n/strings.g.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocaleSettings.useDeviceLocale();
  // Desktop release embedders expose shader filters without Flutter GPU.
  if (!_useFallbackGlass) await LiquidGlass.precache();
  final support = await getApplicationSupportDirectory();
  runApp(TranslationProvider(child: VNVault(support: support)));
}

bool get _useFallbackGlass => Platform.isLinux || Platform.isWindows;

class VNVault extends StatefulWidget {
  const VNVault({required this.support, super.key});
  final Directory support;
  @override
  State<VNVault> createState() => _VNVaultState();
}

class _VNVaultState extends State<VNVault> {
  final _standardRuntime = GameRuntime();
  final _privateRuntime = GameRuntime(private: true);
  LibraryConnection? _standard;
  LibraryConnection? _unlocked;
  late final _vault = VaultController(
    runtime: _privateRuntime,
    onBeforeUnmount: _closePrivate,
  );
  late AppLifecycleListener _lifecycle;
  bool _showUnlock = false;
  Future<void>? _opening;
  bool _closing = false;
  static const _profileChannel = MethodChannel('dev.vnvault/profile');
  int _epoch = 0;
  int _taps = 0;
  Duration _lastTap = Duration.zero;
  Uri? _iosOrigin;
  File get _last => File(p.join(widget.support.path, 'last-server'));

  @override
  void initState() {
    super.initState();
    _vault.addListener(_changed);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        if (_closing) return AppExitResponse.cancel;
        _closing = true;
        try {
          await _vault.lock();
          await _standard?.close();
          return AppExitResponse.exit;
        } on Object {
          return AppExitResponse.cancel;
        } finally {
          _closing = false;
        }
      },
    );
  }

  void _changed() {
    if (_vault.session == null) _showUnlock = false;
    if (mounted) setState(() {});
  }

  Future<void> _closePrivate() async {
    await _opening;
    final old = _unlocked;
    _unlocked = null;
    await old?.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  Future<void> _connect(Uri origin, String key, String profile) async {
    final connection = await LibraryConnection.open(
      origin: origin,
      root: widget.support,
      key: key,
      account: profile,
      runtime: _standardRuntime,
    );
    if (!mounted) {
      await connection.close();
      return;
    }
    try {
      await _last.writeAsString('$origin\n$profile');
    } on FileSystemException {
      // Read-only profiles may still stream.
    }
    if (mounted) setState(() => _standard = connection);
  }

  Future<void> _unlock(Uri? origin, String token, String passphrase) async {
    if (Platform.isIOS) {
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
    final session = origin == null
        ? await _vault.unlock(passphrase, token: token)
        : await _vault.initialize(passphrase, server: origin, token: token);
    if (_vault.session != session) return;
    try {
      await (_opening =
          LibraryConnection.open(
            origin: session.server,
            root: session.root,
            key: session.token,
            runtime: _privateRuntime,
            private: true,
          ).then((connection) {
            _unlocked = connection;
          }));
    } on Object {
      _opening = null;
      await _vault.lock();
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
      await _vault.lock();
    } else {
      final old = _standard;
      setState(() => _standard = null);
      await old?.close();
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
      setState(() => _showUnlock = true);
    }
  }

  @override
  void dispose() {
    ++_epoch;
    if (Platform.isIOS) unawaited(_unlocked?.close());
    _lifecycle.dispose();
    _vault.removeListener(_changed);
    unawaited(_standard?.close());
    unawaited(
      _vault.lock().catchError((Object _) {}).whenComplete(_vault.dispose),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = Platform.isIOS
        ? (_unlocked ?? _standard)
        : (_vault.session != null ? _unlocked : _standard);
    final unlock = _showUnlock && _unlocked == null;
    final body = unlock
        ? UnlockForm(
            configured: _configured,
            onUnlock: _unlock,
            onCancel: _conceal,
          )
        : current == null
        ? ConnectForm(last: _last, onConnect: _connect)
        : Home(onDisconnect: _disconnect);
    final nav = MaterialApp(
      key: ObjectKey(unlock ? this : current),
      title: 'VNVault',
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.gameButtonA):
            const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.gameButtonB):
            const DismissIntent(),
      },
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
        child: _useFallbackGlass
            ? GlassLayer(fake: true, child: child!)
            : child!,
      ),
      home: body,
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
      onUnlock: () async {
        if (_vault.cleanupRequired) {
          try {
            await _vault.lock();
          } on Object {
            return;
          }
          if (!mounted) return;
        }
        if (VaultController.supported &&
            _vault.session == null &&
            !_showUnlock) {
          setState(() => _showUnlock = true);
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
