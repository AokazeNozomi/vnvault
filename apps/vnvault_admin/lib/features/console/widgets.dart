import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/vnvault_client.dart'
    show ServerpodClientBadRequest;

import '../../core/admin.dart';
import '../../core/translations.g.dart';

const ink = Color(0xff102c32);
const green = Color(0xff006750);
const secondary = Color(0xff486066);
const border = Color(0xffd6e1df);
const soft = Color(0xffedf5f2);
const fault = Color(0xffa52d21);

String sizeLabel(Object? value) {
  if (value is! num || value < 0) return 'Unknown';
  if (value < 1024) return '$value B';
  final (divisor, unit) = switch (value) {
    >= 1099511627776 => (1099511627776, 'TiB'),
    >= 1073741824 => (1073741824, 'GiB'),
    >= 1048576 => (1048576, 'MiB'),
    _ => (1024, 'KiB'),
  };
  return '${(value / divisor).toStringAsFixed(1)} $unit';
}

String localTime(String instant) {
  final time = DateTime.tryParse(instant)?.toLocal();
  return time == null ? '' : time.toString().split('.').first;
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
        'VNVault',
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

String reason(Object error) => switch (error) {
  ServerpodClientBadRequest(:final message)
      when message ==
          ServerpodClientBadRequest('stale_extension_review').message =>
    t.console.staleExtensionReview,
  AdminError(status: 401) => t.console.expired,
  AdminError(status: 403) =>
    'This account or browser origin does not have access.',
  AdminError(status: 429) => 'Too many requests. Wait before retrying.',
  AdminError(status: 503) =>
    'Browser access is unavailable. Check the server configuration.',
  AdminError(status: 400) => 'Check the entered values and try again.',
  _ => t.console.error,
};

void notify(BuildContext context, String message, {bool error = false}) {
  final bar = ScaffoldMessenger.of(context);
  bar
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: error ? fault : ink,
        content: Text(message, style: const TextStyle(color: Colors.white)),
      ),
    );
}

/// Always keep the in-flight guard on the control which started the operation.
class ActionButton extends StatefulWidget {
  const ActionButton(
    this.label,
    this.icon,
    this.action, {
    super.key,
    this.primary = false,
    this.destructive = false,
  });
  final String label;
  final IconData icon;
  final Future<void> Function()? action;
  final bool primary;
  final bool destructive;
  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool active = false;
  Future<void> run() async {
    if (active || widget.action == null) return;
    setState(() => active = true);
    try {
      await widget.action!();
    } on Object catch (error) {
      if (mounted) notify(context, reason(error), error: true);
    } finally {
      if (mounted) setState(() => active = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = active
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(widget.icon, size: 18);
    final onPressed = (active || widget.action == null) ? null : run;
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
          Text(reason(e), style: const TextStyle(color: fault)),
          OutlinedButton(onPressed: retry, child: Text(t.console.retry)),
        ],
      ),
    ),
    loading: () => const Padding(
      padding: EdgeInsets.symmetric(vertical: 12),
      child: LinearProgressIndicator(),
    ),
  );
}

Future<bool> confirm(
  BuildContext context,
  String label,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        scrollable: true,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.console.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> prompt(
  BuildContext context,
  String title,
  String label, {
  String? initial,
  bool secret = false,
  int lines = 1,
  String? hint,
  String? description,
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
                  const SizedBox(height: 20),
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
                      ? 'A value is required.'
                      : validate?.call(text.trim()),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.console.cancel),
          ),
          FilledButton(onPressed: accept, child: Text(t.console.confirm)),
        ],
      );
    },
  );
}
