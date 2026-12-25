import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

/// A lookup returns a selected provider ID to the library review flow.
class MetadataLookup extends ConsumerStatefulWidget {
  const MetadataLookup({
    required this.provider,
    required this.name,
    this.matchTitle,
    super.key,
  });

  final String provider;
  final String name;
  final String? matchTitle;

  @override
  ConsumerState<MetadataLookup> createState() => _LookupState();
}

class _LookupState extends ConsumerState<MetadataLookup> {
  late final _query = TextEditingController(text: widget.matchTitle);
  int _page = 1;
  bool _busy = false;
  String? _error;
  Json? _results;
  Json? _details;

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
      final api = ref.read(backendProvider);
      if (key == null) {
        final results = await api.searchMetadata(widget.provider, input, page);
        if (mounted) {
          _results = results;
          _page = page;
        }
      } else {
        final response = await api.lookupMetadata(widget.provider, key);
        if (!mounted) return;
        if (response.field('id') != key || response['available'] == false) {
          _error = t.console.missingRecord;
        } else {
          _details = response;
        }
      }
    } on Object catch (error) {
      if (mounted) _error = reason(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = t.console;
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
              SelectableText(
                [details.field('id'), details.field('title')].join(' · '),
              ),
              for (final field in ['original', 'released', 'rating', 'votes'])
                if (details[field] != null)
                  Text('$field · ${details.field(field)}'),
              for (final developer in details.rows('developers'))
                Text(developer.field('name')),
              if (details['artwork'] != null)
                Text(text.artworkCount(count: details.rows('artwork').length)),
              if (details['description'] != null)
                Text(details.field('description')),
            ] else if (results != null) ...[
              if (results.rows('items').isEmpty) Text(text.empty),
              for (final game in results.rows('items'))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(game.field('title')),
                  subtitle: Text(
                    [
                      game.field('id'),
                      if (game['released'] != null) game.field('released'),
                    ].join(' · '),
                  ),
                  trailing: IconButton(
                    tooltip: text.details,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _busy
                        ? null
                        : () => _lookup(id: game.field('id')),
                  ),
                ),
              Row(
                children: [
                  Expanded(child: Text(text.pageNumber(page: _page))),
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: text.previousPage,
                    onPressed: _busy || _page == 1
                        ? null
                        : () => _lookup(page: _page - 1),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: text.nextPage,
                    onPressed: _busy || results['more'] != true
                        ? null
                        : () => _lookup(page: _page + 1),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(text.close),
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
            onPressed: () => Navigator.pop(context, details.field('id')),
            child: Text(text.chooseMatch),
          ),
        if (widget.matchTitle != null &&
            widget.provider == 'metadata-steamgriddb' &&
            details != null &&
            details.rows('artwork').isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(context, details.field('id')),
            child: Text(text.reviewCover),
          ),
      ],
    );
  }
}
