import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import 'cover_picker_dialog.dart';
import 'library_controller.dart';
import 'library_model.dart';
import 'metadata_lookup_dialog.dart';

class TitleDetailsDialog extends ConsumerStatefulWidget {
  const TitleDetailsDialog(this.entry, {required this.entryId, super.key});

  final LibraryEntry entry;
  final int entryId;

  @override
  ConsumerState<TitleDetailsDialog> createState() => _TitleDetailsDialogState();
}

class _TitleDetailsDialogState extends ConsumerState<TitleDetailsDialog> {
  late String _title = widget.entry.title;
  List<String>? _patches;
  String? _result;
  String? _error;

  int get _id => widget.entryId;

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _result = null;
    });
  }

  void _clearFeedback() {
    if (_error != null || _result != null) {
      setState(() {
        _error = null;
        _result = null;
      });
    }
  }

  String _currentTitle() {
    final loaded = ref.read(detailsProvider(_id)).asData?.value.title;
    return (loaded != null && loaded.isNotEmpty) ? loaded : _title;
  }

  Future<Future<void> Function()?> _prepareEdit({required bool match}) async {
    final text = t.library;
    final value = await prompt(
      context,
      match ? text.vndb : text.edit,
      match ? text.vndbIdLabel : text.titleLabel,
      initial: match ? null : _currentTitle(),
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
        matchTitle: _currentTitle(),
      ),
    );
    if (match == null || !validVndbId.hasMatch(match)) return null;
    return () => _save(match: true, value: match);
  }

  Future<void> _save({required bool match, required String value}) async {
    _clearFeedback();
    final controller = ref.read(libraryControllerProvider.notifier);
    if (match) {
      await controller.matchVndb(_id, value);
    } else {
      await controller.saveTitle(_id, value);
    }
    if (!mounted) return;
    setState(() {
      if (!match) _title = value;
      _result = match ? t.library.matchSaved : t.library.titleUpdated;
    });
  }

  Future<void> _loadPatches() async {
    _clearFeedback();
    final list = await ref
        .read(libraryControllerProvider.notifier)
        .listPatches(_id);
    if (!mounted) return;
    setState(() => _patches = list);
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
              matchTitle: _currentTitle(),
            ),
          );
    if (!mounted || game == null || game.isEmpty) return null;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => CoverPickerDialog(
        entry: _id,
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
          .removeCover(_id, current.version);
      if (mounted) _coverChanged();
    };
  }

  void _coverChanged() {
    setState(() {
      _error = null;
      _result = t.library.coverChanged;
    });
  }

  Future<Future<void> Function()?> _prepareCompose(String patch) async {
    final text = t.library;
    final approved = await confirm(
      context,
      text.composeBuild,
      text.composePrompt(patch: patch, title: _currentTitle()),
    );
    if (!approved) return null;
    return () async {
      _clearFeedback();
      final response = await ref
          .read(libraryControllerProvider.notifier)
          .composeBuild(_id, patch);
      if (!mounted) return;
      setState(() => _result = response.message ?? text.buildComposed);
    };
  }

  @override
  Widget build(BuildContext context) {
    final detailsAsync = ref.watch(detailsProvider(_id));
    final loadedTitle = detailsAsync.asData?.value.title;
    final headerTitle = (loadedTitle != null && loadedTitle.isNotEmpty)
        ? loadedTitle
        : _title;
    return AlertDialog(
      title: Text(headerTitle),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.entry.folder, style: const TextStyle(color: secondary)),
            const SizedBox(height: 14),
            _TitleActions(
              onEditTitle: () => _prepareEdit(match: false),
              onMatchVndb: () => _prepareEdit(match: true),
              onSearchVndb: _prepareSearchVndb,
              onLoadPatches: _loadPatches,
              onError: _setError,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: fault)),
              ),
            if (_result != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_result!, style: const TextStyle(color: green)),
              ),
            if (_patches != null)
              _PatchesSection(
                patches: _patches!,
                onCompose: _prepareCompose,
                onError: _setError,
              ),
            const Divider(height: 28),
            Fetch(
              detailsAsync,
              () => ref.invalidate(detailsProvider(_id)),
              (details) => _TitleMetadataSection(
                details: details,
                fallbackVndbId: widget.entry.vndbId,
                onChooseCover: (cover) => _prepareCover(cover),
                onRefreshCover: (cover) => _prepareCover(cover, refresh: true),
                onRemoveCover: _prepareRemoveCover,
                onError: _setError,
              ),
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

class _TitleActions extends StatelessWidget {
  const _TitleActions({
    required this.onEditTitle,
    required this.onMatchVndb,
    required this.onSearchVndb,
    required this.onLoadPatches,
    required this.onError,
  });

  final Future<Future<void> Function()?> Function() onEditTitle;
  final Future<Future<void> Function()?> Function() onMatchVndb;
  final Future<Future<void> Function()?> Function() onSearchVndb;
  final Future<void> Function() onLoadPatches;
  final ValueChanged<String> onError;

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    return Wrap(
      runSpacing: 8,
      spacing: 8,
      children: [
        ActionButton.prepared(
          text.edit,
          Icons.edit_outlined,
          onEditTitle,
          onError: onError,
        ),
        ActionButton.prepared(
          text.vndb,
          Icons.link,
          onMatchVndb,
          onError: onError,
        ),
        ActionButton.prepared(
          text.findVndb,
          Icons.search,
          onSearchVndb,
          onError: onError,
        ),
        ActionButton(
          text.patch,
          Icons.layers_outlined,
          onLoadPatches,
          onError: onError,
        ),
      ],
    );
  }
}

class _PatchesSection extends StatelessWidget {
  const _PatchesSection({
    required this.patches,
    required this.onCompose,
    required this.onError,
  });

  final List<String> patches;
  final Future<Future<void> Function()?> Function(String patch) onCompose;
  final ValueChanged<String> onError;

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        if (patches.isEmpty) Text(text.noPatches),
        for (final patch in patches)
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
                  () => onCompose(patch),
                  onError: onError,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TitleMetadataSection extends StatelessWidget {
  const _TitleMetadataSection({
    required this.details,
    required this.fallbackVndbId,
    required this.onChooseCover,
    required this.onRefreshCover,
    required this.onRemoveCover,
    required this.onError,
  });

  final TitleDetails details;
  final String? fallbackVndbId;
  final Future<Future<void> Function()?> Function(ReviewedCover? current)
  onChooseCover;
  final Future<Future<void> Function()?> Function(ReviewedCover current)
  onRefreshCover;
  final Future<Future<void> Function()?> Function(ReviewedCover current)
  onRemoveCover;
  final ValueChanged<String> onError;

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    final cover = details.reviewedCover;
    final displayId = details.vndbId.isNotEmpty
        ? details.vndbId
        : (fallbackVndbId ?? text.unmatched);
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
              () => onChooseCover(cover),
              onError: onError,
            ),
            if (cover != null) ...[
              ActionButton.prepared(
                text.refreshCover,
                Icons.refresh,
                () => onRefreshCover(cover),
                onError: onError,
              ),
              ActionButton.prepared(
                text.removeCover,
                Icons.delete_outline,
                () => onRemoveCover(cover),
                destructive: true,
                onError: onError,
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
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(field)),
      ],
    );
  }
}
