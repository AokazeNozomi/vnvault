import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../i18n/strings.g.dart';
import 'admin_error.dart';

void notifyMessage(
  BuildContext context,
  String message, {
  bool error = false,
}) {
  final colors = AppColors.of(context);
  final bar = ScaffoldMessenger.of(context);
  bar
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: error ? colors.statusError : colors.elevated,
        content: Text(
          message,
          style: TextStyle(color: error ? Colors.white : colors.ink),
        ),
      ),
    );
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String? confirmLabel,
  bool destructive = false,
}) async {
  final colors = AppColors.of(context);
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.t.cancel),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: colors.statusError,
                      foregroundColor: Colors.white,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirmLabel ?? title),
            ),
          ],
        ),
      ) ??
      false;
}

Future<String?> promptInput(
  BuildContext context, {
  required String title,
  required String label,
  String? initial,
  bool secret = false,
  int lines = 1,
  String? hint,
  String? description,
  Widget? help,
  String? Function(String text)? validate,
}) async {
  var value = initial ?? '';
  final key = GlobalKey<FormState>();
  return showDialog<String>(
    context: context,
    builder: (context) {
      void accept() {
        if (key.currentState!.validate()) Navigator.pop(context, value.trim());
      }

      return AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (description != null) ...[
                  Text(description),
                  const SizedBox(height: 12),
                ],
                if (help != null) ...[
                  help,
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  initialValue: value,
                  autofocus: true,
                  decoration: InputDecoration(labelText: label, hintText: hint),
                  obscureText: secret,
                  enableSuggestions: false,
                  autocorrect: false,
                  maxLines: lines,
                  onChanged: (text) => value = text,
                  onFieldSubmitted: lines == 1 ? (_) => accept() : null,
                  validator: (text) => text == null || text.trim().isEmpty
                      ? context.t.valueRequired
                      : validate?.call(text.trim()),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.t.cancel),
          ),
          FilledButton(onPressed: accept, child: Text(context.t.confirm)),
        ],
      );
    },
  );
}

/// Neutral grouped card matching the Console / Game Shelf aesthetic.
class ConsoleSectionCard extends StatelessWidget {
  const ConsoleSectionCard({
    required this.title,
    required this.children,
    this.subtitle,
    this.actions = const [],
    this.padding = const EdgeInsets.all(16),
    this.margin = const EdgeInsets.only(bottom: 12),
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (actions.isNotEmpty)
                Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: TextStyle(color: colors.muted, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

/// Keeps the in-flight guard and spinner on the button that executes the task.
/// Use [ConsoleActionButton.prepared] when a dialog must gather confirmation or
/// input first so the spinner only appears after confirmation.
class ConsoleActionButton extends StatefulWidget {
  const ConsoleActionButton(
    this.label,
    this.icon,
    this.action, {
    super.key,
    this.primary = false,
    this.destructive = false,
    this.onError,
  }) : prepare = null;

  const ConsoleActionButton.prepared(
    this.label,
    this.icon,
    this.prepare, {
    super.key,
    this.primary = false,
    this.destructive = false,
    this.onError,
  }) : action = null;

  final String label;
  final IconData? icon;
  final Future<void> Function()? action;
  final Future<Future<void> Function()?> Function()? prepare;
  final bool primary;
  final bool destructive;
  final ValueChanged<String>? onError;

  @override
  State<ConsoleActionButton> createState() => _ConsoleActionButtonState();
}

class _ConsoleActionButtonState extends State<ConsoleActionButton> {
  bool _active = false;
  bool _preparing = false;

  void _report(Object error) {
    final message = errorReason(error, context.t);
    if (widget.onError != null) {
      widget.onError!(message);
    } else if (mounted) {
      notifyMessage(context, message, error: true);
    }
  }

  Future<void> _run() async {
    if (_active || _preparing) return;
    Future<void> Function()? task = widget.action;
    if (widget.prepare != null) {
      _preparing = true;
      try {
        task = await widget.prepare!();
      } on Object catch (error) {
        if (mounted) _report(error);
        return;
      } finally {
        _preparing = false;
      }
      if (task == null || !mounted) return;
    }
    if (task == null) return;
    setState(() => _active = true);
    try {
      await task();
    } on Object catch (error) {
      if (mounted) _report(error);
    } finally {
      if (mounted) setState(() => _active = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final enabled = widget.action != null || widget.prepare != null;
    final onPressed = (_active || !enabled) ? null : _run;
    final spinnerColor = widget.primary
        ? colors.ink.withValues(alpha: 0.72)
        : widget.destructive
        ? colors.statusError
        : colors.ink;
    final destructiveStyle = widget.destructive
        ? OutlinedButton.styleFrom(
            foregroundColor: colors.statusError,
            side: BorderSide(
              color: colors.statusError.withValues(alpha: 0.45),
            ),
          )
        : null;
    if (widget.icon == null) {
      final child = _active
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: spinnerColor,
                  ),
                ),
                const SizedBox(width: 6),
                Text(widget.label),
              ],
            )
          : Text(widget.label);
      return widget.primary
          ? FilledButton(onPressed: onPressed, child: child)
          : OutlinedButton(
              onPressed: onPressed,
              style: destructiveStyle,
              child: child,
            );
    }
    final icon = _active
        ? SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: spinnerColor,
            ),
          )
        : Icon(widget.icon, size: 16);
    return widget.primary
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: Text(widget.label),
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: Text(widget.label),
            style: destructiveStyle,
          );
  }
}

/// Hairline-separated list row inside a [ConsoleSectionCard].
class ConsoleRow extends StatelessWidget {
  const ConsoleRow({
    required this.title,
    this.subtitle,
    this.badges = const [],
    this.icon = Icons.article_outlined,
    this.iconColor,
    this.footer,
    this.actions = const [],
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> badges;
  final IconData icon;
  final Color? iconColor;
  final Widget? footer;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 700;
        final group = Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        );
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.hairline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.elevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.hairline),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        icon,
                        size: 18,
                        color: iconColor ?? colors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                color: colors.ink,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            ...badges,
                          ],
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: TextStyle(
                              color: colors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (footer != null) ...[
                          const SizedBox(height: 8),
                          footer!,
                        ],
                      ],
                    ),
                  ),
                  if (wide && actions.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                      child: group,
                    ),
                  ],
                ],
              ),
              if (!wide && actions.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 10), child: group),
            ],
          ),
        );
      },
    );
  }
}

/// Compact pill badge using neutral or semantic status tones from [AppColors].
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {this.color, super.key});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final fg = color ?? colors.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class ConsolePageBar extends StatelessWidget {
  const ConsolePageBar({
    required this.label,
    this.onPrevious,
    this.onNext,
    super.key,
  });

  final String label;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: colors.muted, fontSize: 12.5),
          ),
        ),
        IconButton(
          tooltip: context.t.previousPage,
          onPressed: onPrevious,
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: context.t.nextPage,
          onPressed: onNext,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

class ConsoleFetch<T> extends StatelessWidget {
  const ConsoleFetch({
    required this.value,
    required this.onRetry,
    required this.builder,
    super.key,
  });

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return value.when(
      skipLoadingOnRefresh: true,
      data: builder,
      error: (error, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              errorReason(error, context.t),
              style: TextStyle(color: colors.statusError, fontSize: 13),
            ),
            OutlinedButton(
              onPressed: onRetry,
              child: Text(context.t.retry),
            ),
          ],
        ),
      ),
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(),
      ),
    );
  }
}
