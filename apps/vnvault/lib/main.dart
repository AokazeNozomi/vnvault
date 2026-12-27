import 'dart:io' show Directory;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/foreground_cover.dart';
import 'app/home.dart';
import 'app/session_coordinator.dart';
import 'features/connections/connection_controller.dart';
import 'features/connections/connection_view.dart';
import 'features/launcher/launcher_controller.dart';
import 'features/launcher/runtime.dart';
import 'features/library/library_repository.dart';
import 'features/settings/settings_controller.dart';
import 'features/vault/unlock_view.dart';
import 'features/vault/vault_controller.dart';
import 'features/vault/vault_guard_view.dart';
import 'features/work/work_controller.dart';
import 'features/work/work_repository.dart';
import 'i18n/strings.g.dart';
import 'ui/art.dart';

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
    if (_coordinator.usesForegroundCover) {
      _foreground = ForegroundCover(_coordinator.conceal);
    }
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
        final screen = coordinator.screen;
        final current = screen is ActiveSession ? screen.session : null;
        final body = switch (screen) {
          StartupScreen(:final blocked) => _SessionNotice(
            message: blocked ? context.t.sessionInUse : null,
            retry: blocked ? coordinator.retryStartup : null,
          ),
          CleanupScreen(:final closing) => _SessionNotice(
            message: closing
                ? context.t.sessionClosing
                : context.t.sessionCleanupFailed,
            retry: closing ? null : coordinator.lock,
          ),
          UnlockScreen() => UnlockForm(
            configured: coordinator.configured,
            onUnlock: coordinator.unlock,
            onCancel: coordinator.conceal,
          ),
          ConnectScreen(:final initialServer, :final initialProfile) =>
            ConnectForm(
              initialServer: initialServer,
              initialProfile: initialProfile,
              onConnect: coordinator.connectStandard,
            ),
          ActiveSession() => Home(onDisconnect: coordinator.disconnect),
        };
        final navKey = switch (screen) {
          CleanupScreen() => ObjectKey(coordinator.vault),
          UnlockScreen() => ObjectKey(coordinator),
          ActiveSession(:final session) => ObjectKey(session.connection),
          StartupScreen() || ConnectScreen() => null,
        };
        final nav = MaterialApp(
          key: navKey,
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
          builder: (context, child) {
            final themed = GlassTheme(
              data: const GlassThemeData(accentColor: accent),
              child: child!,
            );
            if (current == null) return themed;
            return Consumer(
              builder: (context, ref, inner) {
                final solid = ref.watch(
                  settingsProvider.select((p) => p.solid),
                );
                return InheritedGlassSurfaceStyle(
                  surfaceStyle: solid
                      ? GlassSurfaceStyle.solid
                      : GlassSurfaceStyle.glass,
                  child: inner!,
                );
              },
              child: themed,
            );
          },
          home: RouteGlass(child: body),
        );
        final scoped = current == null
            ? nav
            : ProviderScope(
                key: ObjectKey(current.connection),
                overrides: [
                  connectionProvider.overrideWithValue(current.connection),
                  gameRuntimeProvider.overrideWithValue(current.runtime),
                  libraryDatabaseProvider.overrideWithValue(current.database),
                  preferencesStoreProvider.overrideWithValue(current.database),
                  saveMappingStoreProvider.overrideWithValue(current.database),
                  workDatabaseProvider.overrideWithValue(current.jobs),
                  extraSaveFilesProvider.overrideWithValue(
                    current.extraSaveFiles,
                  ),
                ],
                child: nav,
              );
        return VaultGuard(
          controller: coordinator.vault,
          onLock: coordinator.conceal,
          onExit: coordinator.exit,
          onUnlock: coordinator.requestUnlock,
          child: coordinator.usesSecretCornerTap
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
