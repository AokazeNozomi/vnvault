import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/home.dart';
import 'app/session_coordinator.dart';
import 'core/art.dart';
import 'core/foreground_cover.dart';
import 'features/connections/connection_controller.dart';
import 'features/connections/connection_view.dart';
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

class _VNVaultState extends State<VNVault> {
  late final SessionCoordinator _coordinator;
  ForegroundCover? _foreground;

  @override
  void initState() {
    super.initState();
    _coordinator = SessionCoordinator(
      support: widget.support,
      storage: widget.storage,
      startupCheck: widget.startupCheck,
    );
    if (Platform.isIOS) _foreground = ForegroundCover(_coordinator.conceal);
  }

  @override
  void dispose() {
    _foreground?.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coordinator = _coordinator;
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final cleanup = coordinator.cleanupRequired;
        final current = cleanup
            ? null
            : Platform.isIOS
            ? (coordinator.unlocked ?? coordinator.standard)
            : (coordinator.vault.session != null
                  ? coordinator.unlocked
                  : coordinator.standard);
        final unlock = coordinator.showUnlock && coordinator.unlocked == null;
        final body = coordinator.startup != StartupStatus.ready
            ? _SessionNotice(
                message: coordinator.startup == StartupStatus.blocked
                    ? context.t.sessionInUse
                    : null,
                retry: coordinator.startup == StartupStatus.blocked
                    ? coordinator.retryStartup
                    : null,
              )
            : cleanup
            ? _SessionNotice(
                message: coordinator.vault.closing
                    ? context.t.sessionClosing
                    : context.t.sessionCleanupFailed,
                retry: coordinator.vault.closing ? null : coordinator.lock,
              )
            : unlock
            ? UnlockForm(
                configured: coordinator.configured,
                onUnlock: coordinator.unlock,
                onCancel: coordinator.conceal,
              )
            : current == null
            ? ConnectForm(
                last: coordinator.lastServerFile,
                onConnect: coordinator.connectStandard,
              )
            : Home(onDisconnect: coordinator.disconnect);
        final nav = MaterialApp(
          key: ObjectKey(
            cleanup
                ? coordinator.vault
                : unlock
                ? coordinator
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
          controller: coordinator.vault,
          onLock: coordinator.conceal,
          onExit: coordinator.exit,
          onUnlock: () {
            if ((widget.storage != null || VaultController.supported) &&
                coordinator.vault.session == null &&
                !coordinator.showUnlock) {
              coordinator.showUnlockForm();
            }
          },
          child: Platform.isIOS
              ? Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: coordinator.handleSecretTap,
                  child: scoped,
                )
              : scoped,
        );
      },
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
