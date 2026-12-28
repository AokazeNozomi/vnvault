import 'package:material_ui/material_ui.dart';

import 'platform.dart';

/// Neutral Console / Game Shelf design tokens for dark and light themes.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.canvas,
    required this.surface,
    required this.elevated,
    required this.hairline,
    required this.ink,
    required this.muted,
    required this.primaryBg,
    required this.primaryFg,
    required this.statusReady,
    required this.statusWarning,
    required this.statusError,
  });

  final Color canvas;
  final Color surface;
  final Color elevated;
  final Color hairline;
  final Color ink;
  final Color muted;
  final Color primaryBg;
  final Color primaryFg;
  final Color statusReady;
  final Color statusWarning;
  final Color statusError;

  static const dark = AppColors(
    canvas: Color(0xFF0B0B0D),
    surface: Color(0xFF131316),
    elevated: Color(0xFF1A1A1F),
    hairline: Color(0x16FFFFFF),
    ink: Color(0xFFF4F4F6),
    muted: Color(0xFF9A9AA3),
    primaryBg: Color(0xFFF4F4F6),
    primaryFg: Color(0xFF0B0B0D),
    statusReady: Color(0xFF4ADE80),
    statusWarning: Color(0xFFFBBF24),
    statusError: Color(0xFFF87171),
  );

  static const light = AppColors(
    canvas: Color(0xFFF5F5F7),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFECECEF),
    hairline: Color(0x14000000),
    ink: Color(0xFF111114),
    muted: Color(0xFF64646D),
    primaryBg: Color(0xFF111114),
    primaryFg: Color(0xFFFFFFFF),
    statusReady: Color(0xFF16A34A),
    statusWarning: Color(0xFFD97706),
    statusError: Color(0xFFDC2626),
  );

  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ??
      (Theme.of(context).brightness == Brightness.light ? light : dark);

  @override
  AppColors copyWith({
    Color? canvas,
    Color? surface,
    Color? elevated,
    Color? hairline,
    Color? ink,
    Color? muted,
    Color? primaryBg,
    Color? primaryFg,
    Color? statusReady,
    Color? statusWarning,
    Color? statusError,
  }) => AppColors(
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    elevated: elevated ?? this.elevated,
    hairline: hairline ?? this.hairline,
    ink: ink ?? this.ink,
    muted: muted ?? this.muted,
    primaryBg: primaryBg ?? this.primaryBg,
    primaryFg: primaryFg ?? this.primaryFg,
    statusReady: statusReady ?? this.statusReady,
    statusWarning: statusWarning ?? this.statusWarning,
    statusError: statusError ?? this.statusError,
  );

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      primaryBg: Color.lerp(primaryBg, other.primaryBg, t)!,
      primaryFg: Color.lerp(primaryFg, other.primaryFg, t)!,
      statusReady: Color.lerp(statusReady, other.statusReady, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      statusError: Color.lerp(statusError, other.statusError, t)!,
    );
  }
}

/// Builds the neutral console/shelf theme for [brightness].
ThemeData buildAppTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final colors = isDark ? AppColors.dark : AppColors.light;
  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: colors.primaryBg,
    onPrimary: colors.primaryFg,
    secondary: colors.elevated,
    onSecondary: colors.ink,
    error: colors.statusError,
    onError: isDark ? const Color(0xFF0B0B0D) : const Color(0xFFFFFFFF),
    surface: colors.surface,
    onSurface: colors.ink,
    onSurfaceVariant: colors.muted,
    outline: colors.hairline,
    outlineVariant: colors.hairline,
    surfaceContainerLowest: colors.canvas,
    surfaceContainerLow: colors.surface,
    surfaceContainer: colors.surface,
    surfaceContainerHigh: colors.elevated,
    surfaceContainerHighest: colors.elevated,
  );
  final border = OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: colors.hairline),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: colors.canvas,
    canvasColor: colors.canvas,
    dividerColor: colors.hairline,
    focusColor: colors.ink.withValues(alpha: 0.14),
    hoverColor: colors.ink.withValues(alpha: 0.06),
    highlightColor: colors.ink.withValues(alpha: 0.08),
    splashColor: colors.ink.withValues(alpha: 0.08),
    extensions: [colors],
    dividerTheme: DividerThemeData(
      color: colors.hairline,
      thickness: 1,
      space: 1,
    ),
    cardTheme: CardThemeData(
      color: colors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        side: BorderSide(color: colors.hairline),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.elevated,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: colors.hairline),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: colors.canvas,
      foregroundColor: colors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.primaryBg,
        foregroundColor: colors.primaryFg,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.ink,
        side: BorderSide(color: colors.hairline),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: colors.ink,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.elevated,
      hintStyle: TextStyle(color: colors.muted),
      labelStyle: TextStyle(color: colors.muted),
      helperStyle: TextStyle(color: colors.muted),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: colors.ink.withValues(alpha: 0.45)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: colors.statusError),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        borderSide: BorderSide(color: colors.statusError),
      ),
    ),
  );
}

/// On native iOS/iPadOS, shares a single [BackdropGroup] capture across
/// floating glass chrome so no multi-backdrop warnings are emitted. On Desktop
/// and Web, renders [child] directly without shader blurs.
class AppBackdropScope extends StatelessWidget {
  const AppBackdropScope({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Theme.of(context).platform == TargetPlatform.iOS && !isWeb
      ? BackdropGroup(child: child)
      : child;
}
