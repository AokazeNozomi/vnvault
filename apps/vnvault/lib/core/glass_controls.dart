import 'package:flutter/services.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import 'art.dart';

const _activateShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
};

/// Darken light accents so white labels inside [GlassButtonStyle.prominent]
/// maintain readable contrast against the tinted capsule.
Color _prominentTintFor(Color base) {
  if (base.computeLuminance() <= 0.30) return base;
  final hsl = HSLColor.fromColor(base);
  return hsl.withLightness(hsl.lightness.clamp(0.18, 0.28)).toColor();
}

/// Focusable, gamepad-ready wrapper around [GlassButton] with a visible
/// [accent] focus ring.
class FocusableGlassButton extends StatefulWidget {
  const FocusableGlassButton({
    super.key,
    this.label,
    this.icon,
    required this.onPressed,
    this.style = GlassButtonStyle.filled,
    this.height = 44,
    this.width,
    this.shape = const LiquidRoundedSuperellipse(borderRadius: 22),
    this.padding,
    this.tintColor,
    this.surfaceStyle,
    this.useOwnLayer = false,
    this.grouped = false,
    this.enabled = true,
    this.autofocus = false,
    this.tooltip,
    this.semanticLabel,
    this.focusNode,
  });

  final String? label;
  final Widget? icon;
  final VoidCallback? onPressed;
  final GlassButtonStyle style;
  final double? height;
  final double? width;
  final LiquidShape shape;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final GlassSurfaceStyle? surfaceStyle;
  final bool useOwnLayer;
  final bool grouped;
  final bool enabled;
  final bool autofocus;
  final String? tooltip;
  final String? semanticLabel;
  final FocusNode? focusNode;

  @override
  State<FocusableGlassButton> createState() => _FocusableGlassButtonState();
}

class _FocusableGlassButtonState extends State<FocusableGlassButton> {
  bool _focused = false;

  bool get _interactive => widget.enabled && widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    final interactive = _interactive;
    final iconOnly = widget.label == null && widget.icon != null;
    final effectiveWidth = widget.width ?? (iconOnly ? widget.height : null);
    final effectivePadding =
        widget.padding ?? (iconOnly ? EdgeInsets.zero : null);
    final effectiveTint = widget.style == GlassButtonStyle.prominent
        ? _prominentTintFor(
            widget.tintColor ?? GlassTheme.of(context).accentColor,
          )
        : widget.tintColor;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconFg = widget.style == GlassButtonStyle.prominent
        ? Colors.white
        : (isDark ? Colors.white : const Color(0xFF111318));
    final button = iconOnly
        ? GlassButton.custom(
            onTap: interactive ? widget.onPressed : null,
            style: widget.style,
            height: widget.height,
            width: effectiveWidth,
            shape: widget.shape,
            padding: effectivePadding,
            tintColor: effectiveTint,
            surfaceStyle: widget.surfaceStyle,
            useOwnLayer: widget.useOwnLayer,
            grouped: widget.grouped,
            enabled: interactive,
            semanticLabel: widget.semanticLabel ?? widget.tooltip,
            child: IconTheme.merge(
              data: IconThemeData(
                size: 20,
                color: interactive ? iconFg : iconFg.withValues(alpha: 0.42),
              ),
              child: widget.icon!,
            ),
          )
        : GlassButton(
            label: widget.label,
            icon: widget.icon,
            onTap: interactive ? widget.onPressed : null,
            style: widget.style,
            height: widget.height,
            width: effectiveWidth,
            shape: widget.shape,
            padding: effectivePadding,
            tintColor: effectiveTint,
            surfaceStyle: widget.surfaceStyle,
            useOwnLayer: widget.useOwnLayer,
            grouped: widget.grouped,
            enabled: interactive,
            semanticLabel:
                widget.semanticLabel ?? widget.tooltip ?? widget.label,
          );

    Widget child = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: widget.shape.copyWith(
          side: _focused && interactive
              ? const BorderSide(color: accent, width: 2.5)
              : BorderSide.none,
        ),
      ),
      child: button,
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      child = Tooltip(message: widget.tooltip!, child: child);
    }

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus && interactive,
      enabled: interactive,
      mouseCursor: interactive
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      shortcuts: _activateShortcuts,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (interactive) widget.onPressed!();
            return null;
          },
        ),
      },
      onFocusChange: (focused) {
        if (mounted && _focused != focused) setState(() => _focused = focused);
      },
      child: child,
    );
  }
}

/// Focusable, accessible row combining [GlassListTile] and [GlassSwitch].
///
/// Tapping anywhere on the row or activating it with keyboard/gamepad toggles
/// [value].
class FocusableGlassSwitchRow extends StatefulWidget {
  const FocusableGlassSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    required this.value,
    required this.onChanged,
    this.autofocus = false,
    this.enabled = true,
    this.activeColor,
    this.focusNode,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool autofocus;
  final bool enabled;
  final Color? activeColor;
  final FocusNode? focusNode;
  final EdgeInsetsGeometry padding;

  @override
  State<FocusableGlassSwitchRow> createState() =>
      _FocusableGlassSwitchRowState();
}

class _FocusableGlassSwitchRowState extends State<FocusableGlassSwitchRow> {
  bool _focused = false;

  bool get _interactive => widget.enabled && widget.onChanged != null;

  void _toggle() {
    if (_interactive) widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = _interactive;
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus && interactive,
      enabled: interactive,
      mouseCursor: interactive
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      shortcuts: _activateShortcuts,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _toggle();
            return null;
          },
        ),
      },
      onFocusChange: (focused) {
        if (mounted && _focused != focused) setState(() => _focused = focused);
      },
      child: Semantics(
        toggled: widget.value,
        enabled: interactive,
        onTap: interactive ? _toggle : null,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: _focused && interactive
                ? accent.withValues(alpha: 0.10)
                : null,
            border: _focused && interactive
                ? Border.all(color: accent, width: 2)
                : null,
          ),
          child: GlassListTile(
            leading: widget.leading,
            title: widget.title,
            subtitle: widget.subtitle,
            padding: widget.padding,
            enabled: interactive,
            onTap: interactive ? _toggle : null,
            trailing: ExcludeSemantics(
              child: GlassSwitch(
                value: widget.value,
                onChanged: interactive ? widget.onChanged : null,
                activeColor: widget.activeColor,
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
class FocusableGlassSegmentedRow extends StatefulWidget {
  const FocusableGlassSegmentedRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    required this.segments,
    required this.selectedIndex,
    required this.onChanged,
    this.autofocus = false,
    this.enabled = true,
    this.focusNode,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final List<GlassSegment> segments;
  final int selectedIndex;
  final ValueChanged<int>? onChanged;
  final bool autofocus;
  final bool enabled;
  final FocusNode? focusNode;
  final EdgeInsetsGeometry padding;

  @override
  State<FocusableGlassSegmentedRow> createState() =>
      _FocusableGlassSegmentedRowState();
}

class _FocusableGlassSegmentedRowState
    extends State<FocusableGlassSegmentedRow> {
  bool _focused = false;

  bool get _interactive =>
      widget.enabled && widget.onChanged != null && widget.segments.isNotEmpty;

  void _step(int delta) {
    if (!_interactive) return;
    final count = widget.segments.length;
    final next = (widget.selectedIndex + delta + count) % count;
    widget.onChanged!(next);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = _interactive;
    final control = GlassSegmentedControl(
      segments: widget.segments,
      selectedIndex: widget.selectedIndex,
      surfaceStyle: GlassSurfaceStyle.solid,
      height: 36,
      padding: const EdgeInsets.all(3),
      onSegmentSelected: (index) {
        if (interactive) widget.onChanged!(index);
      },
    );

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus && interactive,
      enabled: interactive,
      shortcuts: const {
        ..._activateShortcuts,
        SingleActivator(LogicalKeyboardKey.arrowRight): _CycleSegmentIntent(1),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _CycleSegmentIntent(-1),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _step(1);
            return null;
          },
        ),
        _CycleSegmentIntent: CallbackAction<_CycleSegmentIntent>(
          onInvoke: (intent) {
            _step(intent.delta);
            return null;
          },
        ),
      },
      onFocusChange: (focused) {
        if (mounted && _focused != focused) setState(() => _focused = focused);
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: _focused && interactive
              ? accent.withValues(alpha: 0.10)
              : null,
          border: _focused && interactive
              ? Border.all(color: accent, width: 2)
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 460) {
              return Padding(
                padding: widget.padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassListTile(
                      leading: widget.leading,
                      title: widget.title,
                      subtitle: widget.subtitle,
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
              leading: widget.leading,
              title: widget.title,
              subtitle: widget.subtitle,
              padding: widget.padding,
              enabled: interactive,
              trailing: SizedBox(width: 216, child: control),
            );
          },
        ),
      ),
    );
  }
}

class _CycleSegmentIntent extends Intent {
  const _CycleSegmentIntent(this.delta);
  final int delta;
}
