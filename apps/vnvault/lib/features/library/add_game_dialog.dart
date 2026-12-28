import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/local_workspace_database.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import 'local_game_files.dart';

/// Dialog for adding or editing a manual local game entry stored in
/// `LocalWorkspaceDatabase` (`local/workspace.sqlite`).
class AddGameDialog extends StatefulWidget {
  const AddGameDialog({
    required this.database,
    this.existing,
    super.key,
  });

  final LocalWorkspaceDatabase database;
  final LocalGame? existing;

  static Future<bool?> show(
    BuildContext context, {
    required LocalWorkspaceDatabase database,
    LocalGame? existing,
  }) => showDialog<bool>(
    context: context,
    builder: (_) => AddGameDialog(database: database, existing: existing),
  );

  @override
  State<AddGameDialog> createState() => _AddGameDialogState();
}

class _AddGameDialogState extends State<AddGameDialog> {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _folder = TextEditingController(
    text: widget.existing?.folderPath ?? '',
  );
  late final _executable = TextEditingController(
    text: widget.existing?.executablePath ?? '',
  );
  late final _cover = TextEditingController(
    text: widget.existing?.coverPath ?? '',
  );
  late final _steamAppId = TextEditingController(
    text: widget.existing?.steamAppId?.toString() ?? '',
  );
  List<String> _detected = const [];
  Timer? _scanDebounce;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _folder.addListener(_scheduleScan);
    if (_folder.text.trim().isNotEmpty && isDesktop) {
      unawaited(_scanFolder(_folder.text));
    }
  }

  void _scheduleScan() {
    if (!isDesktop) return;
    _scanDebounce?.cancel();
    _scanDebounce = Timer(
      const Duration(milliseconds: 250),
      () => _scanFolder(_folder.text),
    );
  }

  Future<void> _scanFolder(String path) async {
    final found = await findExecutablesInFolder(path);
    if (!mounted) return;
    setState(() {
      _detected = found;
      if (_executable.text.trim().isEmpty && found.length == 1) {
        _executable.text = found.first;
      }
    });
  }

  @override
  void dispose() {
    _scanDebounce?.cancel();
    _folder.removeListener(_scheduleScan);
    _title.dispose();
    _folder.dispose();
    _executable.dispose();
    _cover.dispose();
    _steamAppId.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final t = context.t;
    final title = _title.text.trim();
    final folder = _folder.text.trim();
    final exe = _executable.text.trim();
    final cover = _cover.text.trim();
    final steamRaw = _steamAppId.text.trim();
    if (title.isEmpty || folder.isEmpty || exe.isEmpty) {
      setState(() => _error = t.folderRequired);
      return;
    }
    int? steamId;
    if (steamRaw.isNotEmpty) {
      steamId = int.tryParse(steamRaw);
      if (steamId == null || steamId <= 0) {
        setState(() => _error = t.error);
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final existing = widget.existing;
      if (existing != null) {
        await widget.database.updateGame(
          existing.id,
          title: title,
          folderPath: folder,
          executablePath: exe,
          coverPath: cover.isEmpty ? null : cover,
          clearCover: cover.isEmpty,
          steamAppId: steamId,
          clearSteamAppId: steamId == null,
        );
      } else {
        await widget.database.addGame(
          title: title,
          folderPath: folder,
          executablePath: exe,
          coverPath: cover.isEmpty ? null : cover,
          steamAppId: steamId,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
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
    final isEdit = widget.existing != null;
    return AlertDialog(
      backgroundColor: colors.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.hairline),
      ),
      title: Text(
        isEdit ? t.editGame : t.addGame,
        style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                autofocus: true,
                enabled: !_busy,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t.gameTitle),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _folder,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t.gameFolder),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _executable,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t.gameExecutable),
              ),
              if (_detected.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  t.detectedExecutables,
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final exe in _detected.take(8))
                      ActionChip(
                        label: Text(exe, style: const TextStyle(fontSize: 12)),
                        onPressed: _busy
                            ? null
                            : () => setState(() => _executable.text = exe),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _cover,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t.coverImagePath),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _steamAppId,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(labelText: t.steamAppIdOptional),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: colors.statusError, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(t.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(t.save),
        ),
      ],
    );
  }
}
