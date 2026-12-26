import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'library_controller.dart';

/// A lookup returns a selected provider ID to the library review flow.
class MetadataLookupDialog extends ConsumerStatefulWidget {
  const MetadataLookupDialog({
    required this.provider,
    required this.name,
    this.matchTitle,
    super.key,
  });

  final String provider;
  final String name;
  final String? matchTitle;

  @override
  ConsumerState<MetadataLookupDialog> createState() =>
      _MetadataLookupDialogState();
}

class _MetadataLookupDialogState extends ConsumerState<MetadataLookupDialog> {
  late final _query = TextEditingController(text: widget.matchTitle);
  int _page = 1;
  bool _busy = false;
  String? _error;
  MetadataSearchResult? _results;
  MetadataRecordDetails? _details;

  bool get _byId => widget.provider == 'metadata-dlsite';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _lookup({int page = 1, String? id}) async {
    final input = _query.text.trim();
    if (input.isEmpty || _busy) return;
    final key = _byId ? input.toUpperCase() : id;
    setState(() {
      _busy = true;
      _error = null;
      _details = null;
      if (id == null) _results = null;
    });
    try {
      final controller = ref.read(libraryControllerProvider.notifier);
      if (key == null) {
        final results = await controller.searchMetadata(
          widget.provider,
          input,
          page,
        );
        if (mounted) {
          _results = results;
          _page = page;
        }
      } else {
        final response = await controller.lookupMetadata(widget.provider, key);
        if (!mounted) return;
        if (response.id != key || !response.available) {
          _error = t.library.missingRecord;
        } else {
          _details = response;
        }
      }
    } on Object catch (error) {
      if (mounted) _error = errorReason(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    final results = _results;
    final details = _details;
    return AlertDialog(
      title: Text(widget.name),
      content: SizedBox(
        width: 540,
        height: MediaQuery.sizeOf(context).height * .5,
        child: ListView(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              enabled: !_busy,
              onChanged: (_) => setState(() {
                _error = null;
                _results = null;
                _details = null;
              }),
              onSubmitted: (_) => _lookup(),
              decoration: InputDecoration(
                labelText: _byId ? text.dlsiteId : text.searchTitle,
                suffixIcon: IconButton(
                  onPressed: _busy || _query.text.trim().isEmpty
                      ? null
                      : () => _lookup(),
                  icon: const Icon(Icons.search),
                  tooltip: text.search,
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: fault)),
            if (details != null) ...[
              SelectableText('${details.id} · ${details.title}'),
              for (final entry in <(String, String?)>[
                (text.metaOriginal, details.original),
                (text.metaReleased, details.released),
                (text.metaRating, details.rating),
                (text.metaVotes, details.votes),
              ])
                if (entry.$2 != null) Text('${entry.$1} · ${entry.$2}'),
              for (final developer in details.developers) Text(developer),
              if (details.artworkCount != null)
                Text(text.artworkCount(count: details.artworkCount!)),
              if (details.description != null) Text(details.description!),
            ] else if (results != null) ...[
              if (results.items.isEmpty) Text(t.common.empty),
              for (final game in results.items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(game.title),
                  subtitle: Text([game.id, ?game.released].join(' · ')),
                  trailing: IconButton(
                    tooltip: text.details,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _busy ? null : () => _lookup(id: game.id),
                  ),
                ),
              PageBar(
                label: t.common.pageNumber(page: _page),
                onPrevious: _busy || _page == 1
                    ? null
                    : () => _lookup(page: _page - 1),
                onNext: _busy || !results.more
                    ? null
                    : () => _lookup(page: _page + 1),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.common.close),
        ),
        if (details != null && results != null)
          TextButton(
            onPressed: () => setState(() => _details = null),
            child: Text(MaterialLocalizations.of(context).backButtonTooltip),
          ),
        if (widget.matchTitle != null &&
            widget.provider == 'metadata-vndb' &&
            details != null)
          FilledButton(
            onPressed: () => Navigator.pop(context, details.id),
            child: Text(text.chooseMatch),
          ),
        if (widget.matchTitle != null &&
            widget.provider == 'metadata-steamgriddb' &&
            details != null &&
            (details.artworkCount ?? 0) > 0)
          FilledButton(
            onPressed: () => Navigator.pop(context, details.id),
            child: Text(text.reviewCover),
          ),
      ],
    );
  }
}
