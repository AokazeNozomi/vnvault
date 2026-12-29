import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';

const _activateShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
};

/// Uppercase muted section label above a [SettingsCard].
class SettingsGroupLabel extends StatelessWidget {
  const SettingsGroupLabel(
    this.text, {
    this.first = false,
    super.key,
  });

  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(2, first ? 0 : 18, 2, 6),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: AppColors.of(context).muted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    ),
  );
}

/// Hairline-bordered neutral Settings card with hairline row dividers and
/// subtle emphasis border while [editing] is active.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    required this.children,
    this.editing = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    super.key,
  });

  final List<Widget> children;
  final bool editing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final spaced = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        spaced.add(Divider(height: 1, thickness: 1, color: colors.hairline));
      }
      spaced.add(children[i]);
    }
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: editing ? colors.ink.withValues(alpha: 0.24) : colors.hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: spaced,
        ),
      ),
    );
  }
}

/// Clean, tag-free row for Settings cards with optional 7px status dot,
/// title, plain middot subtitle, and responsive trailing actions.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.statusDotColor,
    this.actions = const [],
    this.trailing,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(vertical: 12),
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Color? statusDotColor;
  final List<Widget> actions;
  final Widget? trailing;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final titleLine = Row(
      children: [
        if (statusDotColor != null) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: statusDotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: colors.ink,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );

    final sub =
        subtitleWidget ??
        (subtitle != null && subtitle!.isNotEmpty
            ? Text(
                subtitle!,
                style: TextStyle(color: colors.muted, fontSize: 12),
              )
            : null);

    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        titleLine,
        if (sub != null) ...[const SizedBox(height: 2), sub],
      ],
    );

    final actionGroup = actions.isEmpty
        ? null
        : Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          );

    Widget content = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 500 && actionGroup != null;
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: main),
                  if (trailing != null) ...[
                    const SizedBox(width: 12),
                    trailing!,
                  ],
                ],
              ),
              const SizedBox(height: 10),
              actionGroup,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: main),
            if (actionGroup != null) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.6,
                ),
                child: actionGroup,
              ),
            ],
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        );
      },
    );

    content = Padding(padding: padding, child: content);
    if (onTap == null) return content;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: content,
    );
  }
}

/// Focusable row wrapper that shows focus borders only in traditional
/// (keyboard/gamepad) navigation mode and stays outline-free under touch.
class _SettingsFocusShell extends StatefulWidget {
  const _SettingsFocusShell({
    required this.interactive,
    required this.autofocus,
    required this.onActivate,
    required this.builder,
    this.extraShortcuts = const {},
    this.extraActions = const {},
  });

  final bool interactive;
  final bool autofocus;
  final VoidCallback onActivate;
  final Map<ShortcutActivator, Intent> extraShortcuts;
  final Map<Type, Action<Intent>> extraActions;
  final Widget Function(BuildContext context, bool focused) builder;

  @override
  State<_SettingsFocusShell> createState() => _SettingsFocusShellState();
}

class _SettingsFocusShellState extends State<_SettingsFocusShell> {
  bool _focused = false;
  late bool _traditionalHighlight =
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) {
    final next = mode == FocusHighlightMode.traditional;
    if (mounted && _traditionalHighlight != next) {
      setState(() => _traditionalHighlight = next);
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    autofocus: widget.autofocus && widget.interactive,
    enabled: widget.interactive,
    mouseCursor: widget.interactive
        ? SystemMouseCursors.click
        : SystemMouseCursors.basic,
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
    child: widget.builder(
      context,
      _focused && widget.interactive && _traditionalHighlight,
    ),
  );
}

/// Monochrome pill switch row matching the neutral Settings theme.
class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.autofocus = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final interactive = onChanged != null;
    void toggle() {
      if (interactive) onChanged!(!value);
    }

    return _SettingsFocusShell(
      interactive: interactive,
      autofocus: autofocus,
      onActivate: toggle,
      builder: (context, focused) => Semantics(
        toggled: value,
        enabled: interactive,
        onTap: interactive ? toggle : null,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: focused
                ? Border.all(color: colors.ink.withValues(alpha: 0.7), width: 1.5)
                : null,
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: interactive ? toggle : null,
            child: SettingsRow(
              title: title,
              subtitle: subtitle,
              trailing: ExcludeSemantics(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 34,
                  height: 20,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: value ? colors.primaryBg : colors.elevated,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: value ? Colors.transparent : colors.hairline,
                    ),
                  ),
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: value ? colors.primaryFg : colors.muted,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Neutral segmented choice row with keyboard/gamepad cycling.
class SettingsSegmentRow extends StatelessWidget {
  const SettingsSegmentRow({
    required this.title,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    super.key,
  });

  final String title;
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final interactive = onChanged != null && labels.isNotEmpty;
    void step(int delta) {
      if (!interactive) return;
      onChanged!((selectedIndex + delta + labels.length) % labels.length);
    }

    final control = Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: colors.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            Semantics(
              button: true,
              selected: i == selectedIndex,
              enabled: interactive,
              inMutuallyExclusiveGroup: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: interactive ? () => onChanged!(i) : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: i == selectedIndex
                        ? colors.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      color: i == selectedIndex ? colors.ink : colors.muted,
                      fontSize: 12,
                      fontWeight: i == selectedIndex
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return _SettingsFocusShell(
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
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: focused
              ? Border.all(color: colors.ink.withValues(alpha: 0.7), width: 1.5)
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 460;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: colors.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        control,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: colors.ink,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        control,
                      ],
                    ),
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

/// Compact `Edit` / `Done` toggle button used to reveal destructive or
/// management actions only on demand.
class SettingsEditButton extends StatelessWidget {
  const SettingsEditButton({
    required this.editing,
    required this.onPressed,
    super.key,
  });

  final bool editing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return editing
        ? FilledButton(onPressed: onPressed, child: Text(s.done))
        : OutlinedButton(onPressed: onPressed, child: Text(s.edit));
  }
}

/// Compact tag-free segmented sub-tab bar (no count bubbles).
class SettingsSubTabBar<T> extends StatelessWidget {
  const SettingsSubTabBar({
    required this.items,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final List<(T value, String label, Key? key)> items;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label, key) in items)
              Semantics(
                button: true,
                selected: value == selected,
                inMutuallyExclusiveGroup: true,
                child: InkWell(
                  key: key,
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => onSelected(value),
                  child: Ink(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: value == selected
                          ? colors.elevated
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: value == selected ? colors.ink : colors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
