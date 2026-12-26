import 'package:flutter/services.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import 'art.dart';

const _activateShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
};

/// Shared focus/keyboard/gamepad shell for glass controls.
class _FocusableGlassShell extends StatefulWidget {
  const _FocusableGlassShell({
    required this.interactive,
    required this.autofocus,
    required this.onActivate,
    required this.builder,
    this.mouseCursor,
    this.extraShortcuts = const {},
    this.extraActions = const {},
  });

  final bool interactive;
  final bool autofocus;
  final VoidCallback onActivate;
  final MouseCursor? mouseCursor;
  final Map<ShortcutActivator, Intent> extraShortcuts;
  final Map<Type, Action<Intent>> extraActions;
  final Widget Function(BuildContext context, bool focused) builder;

  @override
  State<_FocusableGlassShell> createState() => _FocusableGlassShellState();
}

class _FocusableGlassShellState extends State<_FocusableGlassShell> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    autofocus: widget.autofocus && widget.interactive,
    enabled: widget.interactive,
    mouseCursor: widget.mouseCursor ?? MouseCursor.defer,
    shortcuts: widget.extraShortcuts.isEmpty
        ? _activateShortcuts
        : {..._activateShortcuts, ...widget.extraShortcuts},
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(
        onInvoke: (_) {
          if (widget.interactive) widget.onActivate();
          return null;
        },
      ),
      ...widget.extraActions,
    },
    onFocusChange: (focused) {
      if (mounted && _focused != focused) setState(() => _focused = focused);
    },
    child: widget.builder(context, _focused && widget.interactive),
  );
}

/// Darken light accents so white labels inside [GlassButtonStyle.prominent]
/// maintain readable contrast against the tinted capsule.
Color _prominentTintFor(Color base) {
  if (base.computeLuminance() <= 0.30) return base;
  final hsl = HSLColor.fromColor(base);
  return hsl.withLightness(hsl.lightness.clamp(0.18, 0.28)).toColor();
}

/// Focusable, gamepad-ready wrapper around [GlassButton] with a visible
/// [accent] focus ring.
class FocusableGlassButton extends StatelessWidget {
  const FocusableGlassButton({
    super.key,
    this.label,
    this.icon,
    required this.onPressed,
    this.style = GlassButtonStyle.filled,
    this.height = 44,
    this.width,
    this.shape = const LiquidRoundedSuperellipse(borderRadius: 22),
    this.surfaceStyle,
    this.enabled = true,
    this.autofocus = false,
    this.tooltip,
  });

  final String? label;
  final Widget? icon;
  final VoidCallback? onPressed;
  final GlassButtonStyle style;
  final double? height;
  final double? width;
  final LiquidShape shape;
  final GlassSurfaceStyle? surfaceStyle;
  final bool enabled;
  final bool autofocus;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final interactive = enabled && onPressed != null;
    final iconOnly = label == null && icon != null;
    final effectiveWidth = width ?? (iconOnly ? height : null);
    final effectivePadding = iconOnly ? EdgeInsets.zero : null;
    final effectiveTint = style == GlassButtonStyle.prominent
        ? _prominentTintFor(GlassTheme.of(context).accentColor)
        : null;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconFg = style == GlassButtonStyle.prominent
        ? Colors.white
        : (isDark ? Colors.white : const Color(0xFF111318));
    final button = iconOnly
        ? GlassButton.custom(
            onTap: interactive ? onPressed : null,
            style: style,
            height: height,
            width: effectiveWidth,
            shape: shape,
            padding: effectivePadding,
            tintColor: effectiveTint,
            surfaceStyle: surfaceStyle,
            enabled: interactive,
            semanticLabel: tooltip,
            child: IconTheme.merge(
              data: IconThemeData(
                size: 20,
                color: interactive ? iconFg : iconFg.withValues(alpha: 0.42),
              ),
              child: icon!,
            ),
          )
        : GlassButton(
            label: label,
            icon: icon,
            onTap: interactive ? onPressed : null,
            style: style,
            height: height,
            width: effectiveWidth,
            shape: shape,
            padding: effectivePadding,
            tintColor: effectiveTint,
            surfaceStyle: surfaceStyle,
            enabled: interactive,
            semanticLabel: tooltip ?? label,
          );

    return _FocusableGlassShell(
      interactive: interactive,
      autofocus: autofocus,
      mouseCursor: interactive
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onActivate: () => onPressed?.call(),
      builder: (context, focused) {
        Widget child = DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: shape.copyWith(
              side: focused
                  ? const BorderSide(color: accent, width: 2.5)
                  : BorderSide.none,
            ),
          ),
          child: button,
        );
        if (tooltip != null && tooltip!.isNotEmpty) {
          child = Tooltip(message: tooltip!, child: child);
        }
        return child;
      },
    );
  }
}

/// Focusable, accessible row combining [GlassListTile] and [GlassSwitch].
///
/// Tapping anywhere on the row or activating it with keyboard/gamepad toggles
/// [value].
class FocusableGlassSwitchRow extends StatelessWidget {
  const FocusableGlassSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.autofocus = false,
  });

  final Widget title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool autofocus;

  static const _padding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);

  @override
  Widget build(BuildContext context) {
    final interactive = onChanged != null;
    void toggle() {
      if (interactive) onChanged!(!value);
    }

    return _FocusableGlassShell(
      interactive: interactive,
      autofocus: autofocus,
      mouseCursor: interactive
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onActivate: toggle,
      builder: (context, focused) => Semantics(
        toggled: value,
        enabled: interactive,
        onTap: interactive ? toggle : null,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: _rowFocusDecoration(focused),
          child: GlassListTile(
            title: title,
            padding: _padding,
            enabled: interactive,
            onTap: interactive ? toggle : null,
            trailing: ExcludeSemantics(
              child: GlassSwitch(
                value: value,
                onChanged: interactive ? onChanged : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Focusable row combining [GlassListTile] and [GlassSegmentedControl] with
/// keyboard/gamepad Left/Right/Enter cycling.
class FocusableGlassSegmentedRow extends StatelessWidget {
  const FocusableGlassSegmentedRow({
    super.key,
    required this.title,
    required this.segments,
    required this.selectedIndex,
    required this.onChanged,
  });

  final Widget title;
  final List<GlassSegment> segments;
  final int selectedIndex;
  final ValueChanged<int>? onChanged;

  static const _padding = EdgeInsets.symmetric(horizontal: 16, vertical: 10);

  @override
  Widget build(BuildContext context) {
    final interactive = onChanged != null && segments.isNotEmpty;
    void step(int delta) {
      if (!interactive) return;
      final count = segments.length;
      onChanged!((selectedIndex + delta + count) % count);
    }

    final control = GlassSegmentedControl(
      segments: segments,
      selectedIndex: selectedIndex,
      surfaceStyle: GlassSurfaceStyle.solid,
      height: 36,
      padding: const EdgeInsets.all(3),
      onSegmentSelected: (index) {
        if (interactive) onChanged!(index);
      },
    );

    return _FocusableGlassShell(
      interactive: interactive,
      autofocus: false,
      onActivate: () => step(1),
      extraShortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowRight): _CycleSegmentIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _CycleSegmentIntent(-1),
      },
      extraActions: {
        _CycleSegmentIntent: CallbackAction<_CycleSegmentIntent>(
          onInvoke: (intent) {
            step(intent.delta);
            return null;
          },
        ),
      },
      builder: (context, focused) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: _rowFocusDecoration(focused),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 460) {
              return Padding(
                padding: _padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassListTile(
                      title: title,
                      padding: EdgeInsets.zero,
                      enabled: interactive,
                    ),
                    const SizedBox(height: 8),
                    control,
                  ],
                ),
              );
            }
            return GlassListTile(
              title: title,
              padding: _padding,
              enabled: interactive,
              trailing: SizedBox(width: 216, child: control),
            );
          },
        ),
      ),
    );
  }
}

BoxDecoration _rowFocusDecoration(bool focused) => BoxDecoration(
  color: focused ? accent.withValues(alpha: 0.10) : null,
  border: focused ? Border.all(color: accent, width: 2) : null,
);

class _CycleSegmentIntent extends Intent {
  const _CycleSegmentIntent(this.delta);
  final int delta;
}
