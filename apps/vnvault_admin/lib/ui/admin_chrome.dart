import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/operations.dart';
import '../core/translations.g.dart';
import 'admin_dialogs.dart';
import 'error_reason.dart';

const ink = Color(0xff102c32);
const green = Color(0xff006750);
const secondary = Color(0xff486066);
const border = Color(0xffd6e1df);
const soft = Color(0xffedf5f2);
const fault = Color(0xffa52d21);

extension SectionPresentation on Section {
  IconData get icon => switch (this) {
    Section.overview => Icons.space_dashboard_outlined,
    Section.library => Icons.library_books_outlined,
    Section.extensions => Icons.extension_outlined,
    Section.stores => Icons.storefront_outlined,
    Section.sessions => Icons.desktop_windows_outlined,
    Section.jobs => Icons.pending_actions_outlined,
    Section.storage => Icons.storage_outlined,
    Section.keys => Icons.vpn_key_outlined,
  };

  String get label => switch (this) {
    Section.overview => t.common.overview,
    Section.library => t.common.library,
    Section.extensions => t.common.extensions,
    Section.stores => t.common.stores,
    Section.sessions => t.common.sessions,
    Section.jobs => t.common.jobs,
    Section.storage => t.common.storage,
    Section.keys => t.common.keys,
  };
}

class Brand extends StatelessWidget {
  const Brand({super.key, this.inverse = false});
  final bool inverse;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        decoration: BoxDecoration(
          color: inverse ? const Color(0xff92e3c1) : green,
          borderRadius: BorderRadius.circular(10),
        ),
        width: 38,
        height: 38,
        child: Icon(
          Icons.bookmarks_rounded,
          color: inverse ? ink : Colors.white,
          size: 22,
        ),
      ),
      const SizedBox(width: 12),
      Text(
        t.common.appName,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 22,
          letterSpacing: -.6,
          color: inverse ? Colors.white : ink,
        ),
      ),
    ],
  );
}

/// Keeps the in-flight guard and spinner on the button that executes the task.
/// Use [ActionButton.prepared] when a dialog must gather confirmation or input
/// first so the spinner only appears after the operator confirms.
class ActionButton extends StatefulWidget {
  const ActionButton(
    this.label,
    this.icon,
    this.action, {
    super.key,
    this.primary = false,
    this.destructive = false,
    this.onError,
  }) : prepare = null;

  const ActionButton.prepared(
    this.label,
    this.icon,
    this.prepare, {
    super.key,
    this.primary = false,
    this.destructive = false,
    this.onError,
  }) : action = null;

  final String label;
  final IconData icon;
  final Future<void> Function()? action;
  final Future<Future<void> Function()?> Function()? prepare;
  final bool primary;
  final bool destructive;
  final ValueChanged<String>? onError;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _active = false;
  bool _preparing = false;

  void _report(Object error) {
    final message = errorReason(error);
    if (widget.onError != null) {
      widget.onError!(message);
    } else if (mounted) {
      notify(context, message, error: true);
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
    final enabled = widget.action != null || widget.prepare != null;
    final icon = _active
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(widget.icon, size: 18);
    final onPressed = (_active || !enabled) ? null : _run;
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
            style: widget.destructive
                ? OutlinedButton.styleFrom(foregroundColor: fault)
                : null,
          );
  }
}

class Pane extends StatelessWidget {
  const Pane(
    this.title, {
    super.key,
    this.subtitle,
    this.actions = const [],
    required this.children,
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 20),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            if (actions.isNotEmpty)
              Wrap(runSpacing: 8, spacing: 8, children: actions),
          ],
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(subtitle!, style: const TextStyle(color: secondary)),
          ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );
}

class RecordRow extends StatelessWidget {
  const RecordRow(
    this.title, {
    super.key,
    this.subtitle,
    this.icon = Icons.article_outlined,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 760;
      final group = Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: actions,
      );
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: soft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(icon, size: 20, color: green),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(
                          subtitle!,
                          style: const TextStyle(
                            color: secondary,
                            fontSize: 13,
                          ),
                        ),
                    ],
                  ),
                ),
                if (wide && actions.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .62),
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

class PageBar extends StatelessWidget {
  const PageBar({required this.label, this.onPrevious, this.onNext, super.key});

  final String label;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        tooltip: t.common.previousPage,
        onPressed: onPrevious,
        icon: const Icon(Icons.chevron_left),
      ),
      IconButton(
        tooltip: t.common.nextPage,
        onPressed: onNext,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );
}

class Fetch<T> extends StatelessWidget {
  const Fetch(this.value, this.retry, this.content, {super.key});
  final AsyncValue<T> value;
  final VoidCallback retry;
  final Widget Function(T) content;

  @override
  Widget build(BuildContext context) => value.when(
    skipLoadingOnRefresh: true,
    data: content,
    error: (e, _) => Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        runSpacing: 8,
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(errorReason(e), style: const TextStyle(color: fault)),
          OutlinedButton(onPressed: retry, child: Text(t.common.retry)),
        ],
      ),
    ),
    loading: () => const Padding(
      padding: EdgeInsets.symmetric(vertical: 12),
      child: LinearProgressIndicator(),
    ),
  );
}
