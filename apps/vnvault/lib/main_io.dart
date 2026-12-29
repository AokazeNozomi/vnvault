import 'dart:io' show Directory;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app_shell.dart';
import 'app/foreground_cover.dart';
import 'app/session_coordinator.dart';
import 'core/preferences.dart';
import 'core/session_providers.dart';
import 'core/theme.dart';
import 'features/auth/auth_controller.dart';
import 'features/connections/connection_controller.dart';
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

ThemeMode _toThemeMode(ThemePreference pref) => switch (pref) {
  ThemePreference.dark => ThemeMode.dark,
  ThemePreference.light => ThemeMode.light,
  ThemePreference.system => ThemeMode.system,
};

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
    this.auth,
    super.key,
  });
  final Directory support;
  final VaultStorage? storage;
  final Future<bool> Function()? startupCheck;
  final AuthController? auth;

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
      auth: widget.auth,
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

  Widget _buildMaterialApp({
    required BuildContext context,
    required Key? navKey,
    required Widget body,
    required ThemeMode themeMode,
    required bool watchSolid,
  }) => MaterialApp(
    key: navKey,
    title: 'VNVault',
    shortcuts: VNVault.shortcuts,
    debugShowCheckedModeBanner: false,
    locale: TranslationProvider.of(context).flutterLocale,
    supportedLocales: AppLocaleUtils.supportedLocales,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    themeMode: themeMode,
    builder: (context, child) {
      final colors = AppColors.of(context);
      final themed = AppBackdropScope(
        child: GlassTheme(
          data: GlassThemeData(accentColor: colors.primaryBg),
          child: child!,
        ),
      );
      if (!watchSolid) return themed;
      return Consumer(
        builder: (context, ref, inner) {
          final solid = ref.watch(settingsProvider.select((p) => p.solid));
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

  @override
  Widget build(BuildContext context) {
    final coordinator = _coordinator;
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final screen = coordinator.screen;
        final Widget scoped = switch (screen) {
          StartupScreen(:final blocked) => _buildMaterialApp(
            context: context,
            navKey: null,
            body: _SessionNotice(
              message: blocked ? context.t.sessionInUse : null,
              retry: blocked ? coordinator.retryStartup : null,
            ),
            themeMode: ThemeMode.dark,
            watchSolid: false,
          ),
          CleanupScreen(:final closing) => _buildMaterialApp(
            context: context,
            navKey: ObjectKey(coordinator.vault),
            body: _SessionNotice(
              message: closing
                  ? context.t.sessionClosing
                  : context.t.sessionCleanupFailed,
              retry: closing ? null : coordinator.lock,
            ),
            themeMode: ThemeMode.dark,
            watchSolid: false,
          ),
          UnlockScreen() => _buildMaterialApp(
            context: context,
            navKey: ObjectKey(coordinator),
            body: UnlockForm(
              configured: coordinator.configured,
              onUnlock: coordinator.unlock,
              onCancel: coordinator.conceal,
            ),
            themeMode: ThemeMode.dark,
            watchSolid: false,
          ),
          LocalOnlyScreen() => ProviderScope(
            key: const ValueKey('local-workspace-scope'),
            retry: (_, _) => null,
            overrides: [
              hasServerConnectionProvider.overrideWithValue(false),
              isAdminProvider.overrideWithValue(false),
              isPrivateVaultProvider.overrideWithValue(false),
              optionalLocalWorkspaceDatabaseProvider.overrideWithValue(
                coordinator.localWorkspace,
              ),
              optionalAuthControllerProvider.overrideWithValue(
                coordinator.auth,
              ),
              gameRuntimeProvider.overrideWithValue(coordinator.localRuntime),
              preferencesStoreProvider.overrideWithValue(
                coordinator.localWorkspace,
              ),
              initialPreferencesProvider.overrideWithValue(
                coordinator.localPreferences,
              ),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final themePref = ref.watch(
                  settingsProvider.select((p) => p.theme),
                );
                return _buildMaterialApp(
                  context: context,
                  navKey: const ValueKey('local-workspace-nav'),
                  body: AppShell(onDisconnect: coordinator.disconnect),
                  themeMode: _toThemeMode(themePref),
                  watchSolid: true,
                );
              },
            ),
          ),
          ActiveSession(:final session) => () {
            final isPrivate = session.connection.private;
            return ProviderScope(
              key: ObjectKey(session.connection),
              retry: (_, _) => null,
              overrides: [
                hasServerConnectionProvider.overrideWithValue(true),
                isPrivateVaultProvider.overrideWithValue(isPrivate),
                isAdminProvider.overrideWithValue(
                  !isPrivate && coordinator.auth.state.isAdmin,
                ),
                optionalLocalWorkspaceDatabaseProvider.overrideWithValue(
                  isPrivate ? null : coordinator.localWorkspace,
                ),
                optionalAuthControllerProvider.overrideWithValue(
                  isPrivate ? null : coordinator.auth,
                ),
                connectionProvider.overrideWithValue(session.connection),
                gameRuntimeProvider.overrideWithValue(session.runtime),
                libraryDatabaseProvider.overrideWithValue(session.database),
                if (isPrivate)
                  preferencesStoreProvider.overrideWithValue(session.database)
                else
                  initialPreferencesProvider.overrideWithValue(
                    coordinator.localPreferences,
                  ),
                saveMappingStoreProvider.overrideWithValue(session.database),
                workDatabaseProvider.overrideWithValue(session.jobs),
                extraSaveFilesProvider.overrideWithValue(
                  session.extraSaveFiles,
                ),
              ],
              child: Consumer(
                builder: (context, ref, _) {
                  final themePref = ref.watch(
                    settingsProvider.select((p) => p.theme),
                  );
                  return _buildMaterialApp(
                    context: context,
                    navKey: ObjectKey(session.connection),
                    body: AppShell(onDisconnect: coordinator.disconnect),
                    themeMode: _toThemeMode(themePref),
                    watchSolid: true,
                  );
                },
              ),
            );
          }(),
        };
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
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      backgroundColor: colors.canvas,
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
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.ink),
                    ),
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
}
