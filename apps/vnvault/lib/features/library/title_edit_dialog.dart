import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';

enum TitleEditMode { title, patches }

/// Neutral admin modal for editing a server title override or inspecting and
/// applying server-side patches.
class TitleEditDialog extends ConsumerStatefulWidget {
  const TitleEditDialog({
    required this.entryId,
    required this.currentTitle,
    this.initialMode = TitleEditMode.title,
    super.key,
  });

  final int entryId;
  final String currentTitle;
  final TitleEditMode initialMode;

  static Future<bool?> show(
    BuildContext context, {
    required int entryId,
    required String currentTitle,
    TitleEditMode initialMode = TitleEditMode.title,
  }) => showDialog<bool>(
    context: context,
    builder: (_) => TitleEditDialog(
      entryId: entryId,
      currentTitle: currentTitle,
      initialMode: initialMode,
    ),
  );

  @override
  ConsumerState<TitleEditDialog> createState() => _TitleEditDialogState();
}

class _TitleEditDialogState extends ConsumerState<TitleEditDialog> {
  late final _title = TextEditingController(text: widget.currentTitle);
  late TitleEditMode _mode = widget.initialMode;
  List<String>? _patches;
  bool _busy = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_mode == TitleEditMode.patches) _loadPatches();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _saveTitle() async {
    final value = _title.text.trim();
    if (_busy || value.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      await connection.track(
        () => connection.client.admin.execute(
          'override',
          jsonEncode({'id': widget.entryId, 'title': value}),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = context.t.error;
        });
      }
    }
  }

  Future<void> _loadPatches() async {
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      final raw = await connection.track(
        () => connection.client.admin.execute(
          'patches',
          jsonEncode({'id': widget.entryId}),
        ),
      );
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final list = json['patches'] is List
          ? (json['patches'] as List).whereType<String>().toList()
          : const <String>[];
      if (!mounted) return;
      setState(() {
        _patches = list;
        _busy = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = context.t.error;
        });
      }
    }
  }

  Future<void> _compose(String patch) async {
    final t = context.t;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t.composeBuild),
        content: Text(t.composePrompt(patch: patch, title: widget.currentTitle)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(t.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.composeBuild),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      final raw = await connection.track(
        () => connection.client.admin.execute(
          'compose',
          jsonEncode({'id': widget.entryId, 'patch': patch}),
        ),
      );
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = json['message'] is String
            ? json['message'] as String
            : t.buildComposed;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = t.error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final patches = _patches;

    return AlertDialog(
      backgroundColor: colors.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.hairline),
      ),
      title: Text(
        _mode == TitleEditMode.title ? t.editTitle : t.patches,
        style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<TitleEditMode>(
                segments: [
                  ButtonSegment(
                    value: TitleEditMode.title,
                    label: Text(t.editTitle),
                  ),
                  ButtonSegment(
                    value: TitleEditMode.patches,
                    label: Text(t.patches),
                  ),
                ],
                selected: {_mode},
                showSelectedIcon: false,
                onSelectionChanged: _busy
                    ? null
                    : (next) {
                        setState(() {
                          _mode = next.first;
                          _error = null;
                          _status = null;
                        });
                        if (_mode == TitleEditMode.patches &&
                            _patches == null) {
                          _loadPatches();
                        }
                      },
              ),
              const SizedBox(height: 16),
              if (_busy) const LinearProgressIndicator(),
              if (_mode == TitleEditMode.title) ...[
                TextField(
                  controller: _title,
                  autofocus: true,
                  enabled: !_busy,
                  onSubmitted: (_) => _saveTitle(),
                  decoration: InputDecoration(labelText: t.gameTitle),
                ),
              ] else ...[
                if (patches != null && patches.isEmpty)
                  Text(
                    t.noPatches,
                    style: TextStyle(color: colors.muted, fontSize: 13.5),
                  )
                else if (patches != null)
                  for (final patch in patches)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.layers_outlined,
                        color: colors.muted,
                      ),
                      title: Text(patch, style: TextStyle(color: colors.ink)),
                      trailing: TextButton(
                        onPressed: _busy ? null : () => _compose(patch),
                        child: Text(t.composeBuild),
                      ),
                    ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: colors.statusError, fontSize: 13),
                ),
              ],
              if (_status != null) ...[
                const SizedBox(height: 12),
                Text(
                  _status!,
                  style: TextStyle(color: colors.statusReady, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t.close),
        ),
        if (_mode == TitleEditMode.title)
          FilledButton(
            onPressed: _busy ? null : _saveTitle,
            child: Text(t.save),
          ),
      ],
    );
  }
}
