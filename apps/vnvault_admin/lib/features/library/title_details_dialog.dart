import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'cover_picker_dialog.dart';
import 'library_controller.dart';
import 'metadata_lookup_dialog.dart';

class TitleDetailsDialog extends ConsumerStatefulWidget {
  const TitleDetailsDialog(this.entry, {super.key});
  final LibraryEntry entry;

  @override
  ConsumerState<TitleDetailsDialog> createState() => _TitleDetailsDialogState();
}

class _TitleDetailsDialogState extends ConsumerState<TitleDetailsDialog> {
  late String title = widget.entry.title;
  int get id => widget.entry.id!;
  List<String>? patches;
  String? result;
  String? error;

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      error = message;
      result = null;
    });
  }

  void _clearFeedback() {
    if (error != null || result != null) {
      setState(() {
        error = null;
        result = null;
      });
    }
  }

  Future<Future<void> Function()?> _prepareEdit({required bool match}) async {
    final text = t.library;
    final value = await prompt(
      context,
      match ? text.vndb : text.edit,
      match ? text.vndbIdLabel : text.titleLabel,
      initial: match ? null : title,
      hint: match ? text.vndbHint : null,
      validate: (s) =>
          match && !validVndbId.hasMatch(s) ? text.invalidVndb : null,
    );
    if (value == null) return null;
    return () => _save(match: match, value: value);
  }

  Future<Future<void> Function()?> _prepareSearchVndb() async {
    final match = await showDialog<String>(
      context: context,
      builder: (_) => MetadataLookupDialog(
        provider: 'metadata-vndb',
        name: t.library.findVndb,
        matchTitle: title,
      ),
    );
    if (match == null || !validVndbId.hasMatch(match)) return null;
    return () => _save(match: true, value: match);
  }

  Future<void> _save({required bool match, required String value}) async {
    _clearFeedback();
    final controller = ref.read(libraryControllerProvider.notifier);
    if (match) {
      await controller.matchVndb(id, value);
    } else {
      await controller.saveTitle(id, value);
    }
    if (!mounted) return;
    setState(() {
      if (!match) title = value;
      result = match ? t.library.matchSaved : t.library.titleUpdated;
    });
  }

  Future<void> _loadPatches() async {
    _clearFeedback();
    final list = await ref
        .read(libraryControllerProvider.notifier)
        .listPatches(id);
    if (!mounted) return;
    setState(() => patches = list);
  }

  Future<Future<void> Function()?> _prepareCover(
    ReviewedCover? current, {
    bool refresh = false,
  }) async {
    final game = refresh
        ? current?.game
        : await showDialog<String>(
            context: context,
            builder: (_) => MetadataLookupDialog(
              provider: 'metadata-steamgriddb',
              name: t.library.chooseCover,
              matchTitle: title,
            ),
          );
    if (!mounted || game == null || game.isEmpty) return null;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => CoverPickerDialog(
        entry: id,
        game: game,
        index: refresh ? current!.index : 0,
        version: current?.version,
      ),
    );
    if (mounted && saved == true) _coverChanged();
    return null;
  }

  Future<Future<void> Function()?> _prepareRemoveCover(
    ReviewedCover current,
  ) async {
    final text = t.library;
    final approved = await confirm(
      context,
      text.removeCover,
      text.removeCoverPrompt,
    );
    if (!approved) return null;
    return () async {
      _clearFeedback();
      await ref
          .read(libraryControllerProvider.notifier)
          .removeCover(id, current.version);
      if (mounted) _coverChanged();
    };
  }

  void _coverChanged() {
    setState(() {
      error = null;
      result = t.library.coverChanged;
    });
  }

  Future<Future<void> Function()?> _prepareCompose(String patch) async {
    final text = t.library;
    final approved = await confirm(
      context,
      text.composeBuild,
      text.composePrompt(patch: patch, title: title),
    );
    if (!approved) return null;
    return () async {
      _clearFeedback();
      final response = await ref
          .read(libraryControllerProvider.notifier)
          .composeBuild(id, patch);
      if (!mounted) return;
      setState(() => result = response.message ?? text.buildComposed);
    };
  }

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.entry.folder, style: const TextStyle(color: secondary)),
            const SizedBox(height: 14),
            Wrap(
              runSpacing: 8,
              spacing: 8,
              children: [
                ActionButton.prepared(
                  text.edit,
                  Icons.edit_outlined,
                  () => _prepareEdit(match: false),
                  onError: _setError,
                ),
                ActionButton.prepared(
                  text.vndb,
                  Icons.link,
                  () => _prepareEdit(match: true),
                  onError: _setError,
                ),
                ActionButton.prepared(
                  text.findVndb,
                  Icons.search,
                  _prepareSearchVndb,
                  onError: _setError,
                ),
                ActionButton(
                  text.patch,
                  Icons.layers_outlined,
                  _loadPatches,
                  onError: _setError,
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: const TextStyle(color: fault)),
              ),
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(result!, style: const TextStyle(color: green)),
              ),
            if (patches != null) ...[
              const Divider(height: 28),
              if (patches!.isEmpty) Text(text.noPatches),
              for (final patch in patches!)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(patch),
                      ActionButton.prepared(
                        text.compose,
                        Icons.layers_outlined,
                        () => _prepareCompose(patch),
                        onError: _setError,
                      ),
                    ],
                  ),
                ),
            ],
            const Divider(height: 28),
            Fetch(
              ref.watch(detailsProvider(id)),
              () => ref.invalidate(detailsProvider(id)),
              (details) {
                final cover = details.reviewedCover;
                final displayId = details.vndbId.isNotEmpty
                    ? details.vndbId
                    : (widget.entry.vndbId ?? text.unmatched);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionButton.prepared(
                          text.chooseCover,
                          Icons.photo_library_outlined,
                          () => _prepareCover(cover),
                          onError: _setError,
                        ),
                        if (cover != null) ...[
                          ActionButton.prepared(
                            text.refreshCover,
                            Icons.refresh,
                            () => _prepareCover(cover, refresh: true),
                            onError: _setError,
                          ),
                          ActionButton.prepared(
                            text.removeCover,
                            Icons.delete_outline,
                            () => _prepareRemoveCover(cover),
                            destructive: true,
                            onError: _setError,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      text.vndbIdPrefix(id: displayId),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final field in details.visibleFields)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(field),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.common.close),
        ),
      ],
    );
  }
}
