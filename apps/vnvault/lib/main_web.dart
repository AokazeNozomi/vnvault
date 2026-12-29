import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_shell.dart';
import 'core/preferences.dart';
import 'core/session_providers.dart';
import 'core/theme.dart';
import 'core/web_navigation.dart';
import 'core/web_scroll_behavior.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/web_sign_in_view.dart';
import 'features/connections/connection_controller.dart';
import 'features/launcher/runtime.dart';
import 'features/library/library_repository.dart';
import 'features/settings/settings_controller.dart';
import 'features/work/work_repository.dart';
import 'i18n/strings.g.dart';

ThemeMode _toThemeMode(ThemePreference pref) => switch (pref) {
  ThemePreference.dark => ThemeMode.dark,
  ThemePreference.light => ThemeMode.light,
  ThemePreference.system => ThemeMode.system,
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocaleSettings.useDeviceLocale();
  runApp(TranslationProvider(child: const VNVault()));
}

class VNVault extends StatefulWidget {
  const VNVault({this.auth, super.key});

  final AuthController? auth;

  @override
  State<VNVault> createState() => _VNVaultState();
}

class _VNVaultState extends State<VNVault> {
  late final AuthController _auth = widget.auth ?? AuthController();
  late final bool _ownsAuth = widget.auth == null;
  LibraryConnection? _connection;
  LibraryDatabase? _database;
  WorkDatabase? _jobs;
  GameRuntime? _runtime;

  @override
  void initState() {
    super.initState();
    _auth.addListener(_onAuthChanged);
    unawaited(_auth.refreshStatus());
  }

  void _onAuthChanged() {
    final state = _auth.state;
    if (state.isConnected && state.origin != null && _connection == null) {
      _connection = createWebLibraryConnection(
        state.origin!,
        onUnauthorized: () => unawaited(_auth.refreshStatus()),
      );
      _database = LibraryDatabase.memory();
      _jobs = WorkDatabase.memory();
      _runtime = GameRuntime();
    } else if (!state.isConnected && _connection != null) {
      unawaited(_connection!.close());
      _connection = null;
      _database = null;
      _jobs = null;
      _runtime = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    final redirect = await _auth.logout();
    if (redirect != null) {
      navigateSameOrigin(redirect);
    }
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    unawaited(_connection?.close());
    if (_ownsAuth) _auth.dispose();
    super.dispose();
  }

  Widget _buildApp({
    required BuildContext context,
    required Widget home,
    required ThemeMode themeMode,
    bool watchSolid = false,
  }) => MaterialApp(
    title: 'VNVault',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const WebScrollBehavior(),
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
          child: WebBottomEdgeScrollGuard(child: child!),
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
    home: home,
  );

  @override
  Widget build(BuildContext context) {
    final state = _auth.state;
    final connection = _connection;
    final queryParams = Uri.base.queryParameters;
    final pairingParams = sanitizePairingParams(queryParams);
    final isPairFlow = pairingParams['pair'] == '1';

    if (!state.isConnected || connection == null) {
      return _buildApp(
        context: context,
        home: WebSignInView(auth: _auth, pairingParams: pairingParams),
        themeMode: ThemeMode.dark,
      );
    }

    if (isPairFlow) {
      return _buildApp(
        context: context,
        home: DeviceApproveView(auth: _auth, queryParams: pairingParams),
        themeMode: ThemeMode.dark,
      );
    }

    return ProviderScope(
      key: ObjectKey(connection),
      retry: (_, _) => null,
      overrides: [
        hasServerConnectionProvider.overrideWithValue(true),
        isAdminProvider.overrideWithValue(state.isAdmin),
        isPrivateVaultProvider.overrideWithValue(false),
        optionalLocalWorkspaceDatabaseProvider.overrideWithValue(null),
        optionalAuthControllerProvider.overrideWithValue(_auth),
        connectionProvider.overrideWithValue(connection),
        gameRuntimeProvider.overrideWithValue(_runtime!),
        libraryDatabaseProvider.overrideWithValue(_database!),
        preferencesStoreProvider.overrideWithValue(_database!),
        workDatabaseProvider.overrideWithValue(_jobs!),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          final themePref = ref.watch(settingsProvider.select((p) => p.theme));
          return _buildApp(
            context: context,
            home: AppShell(onDisconnect: _logout),
            themeMode: _toThemeMode(themePref),
            watchSolid: true,
          );
        },
      ),
    );
  }
}
