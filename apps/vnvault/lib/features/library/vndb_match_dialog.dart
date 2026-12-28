import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';

final class _LookupItem {
  const _LookupItem({required this.id, required this.title, this.released});
  final String id;
  final String title;
  final String? released;
}

final class _LookupDetails {
  const _LookupDetails({
    required this.id,
    required this.title,
    required this.available,
    this.original,
    this.released,
    this.rating,
    this.description,
    this.developers = const [],
    this.artworkCount,
  });

  final String id;
  final String title;
  final bool available;
  final String? original;
  final String? released;
  final String? rating;
  final String? description;
  final List<String> developers;
  final int? artworkCount;
}

/// Neutral lookup modal for matching VNDB records (`metadata-vndb`) or
/// choosing SteamGridDB games (`metadata-steamgriddb`).
class VndbMatchDialog extends ConsumerStatefulWidget {
  const VndbMatchDialog({
    required this.provider,
    required this.title,
    this.initialQuery,
    super.key,
  });

  final String provider;
  final String title;
  final String? initialQuery;

  static Future<String?> show(
    BuildContext context, {
    required String provider,
    required String title,
    String? initialQuery,
  }) => showDialog<String>(
    context: context,
    builder: (_) => VndbMatchDialog(
      provider: provider,
      title: title,
      initialQuery: initialQuery,
    ),
  );

  @override
  ConsumerState<VndbMatchDialog> createState() => _VndbMatchDialogState();
}

class _VndbMatchDialogState extends ConsumerState<VndbMatchDialog> {
  late final _query = TextEditingController(text: widget.initialQuery ?? '');
  int _page = 1;
  bool _busy = false;
  bool _more = false;
  String? _error;
  List<_LookupItem>? _results;
  _LookupDetails? _details;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _lookup({int page = 1, String? id}) async {
    final input = _query.text.trim();
    if (input.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _details = null;
      if (id == null) _results = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      if (id == null) {
        final raw = await connection.track(
          () => connection.client.extension.invoke(
            widget.provider,
            'search',
            jsonEncode({'query': input, 'page': page}),
          ),
        );
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final rawItems = json['items'];
        final items = rawItems is List
            ? rawItems
                  .whereType<Map<String, dynamic>>()
                  .map(
                    (row) => _LookupItem(
                      id: row['id']?.toString() ?? '',
                      title: row['title']?.toString() ?? '',
                      released: row['released']?.toString(),
                    ),
                  )
                  .where((item) => item.id.isNotEmpty)
                  .toList()
            : const <_LookupItem>[];
        if (!mounted) return;
        setState(() {
          _results = items;
          _more = json['more'] == true;
          _page = page;
        });
      } else {
        final raw = await connection.track(
          () => connection.client.extension.invoke(
            widget.provider,
            'details',
            jsonEncode({'id': id}),
          ),
        );
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final rawDevs = json['developers'];
        final devs = rawDevs is List
            ? rawDevs
                  .whereType<Map<String, dynamic>>()
                  .map((d) => d['name']?.toString() ?? '')
                  .where((name) => name.isNotEmpty)
                  .toList()
            : const <String>[];
        final rawArtwork = json['artwork'];
        final details = _LookupDetails(
          id: json['id']?.toString() ?? '',
          title: json['title']?.toString() ?? '',
          available: json['available'] != false,
          original: json['original']?.toString(),
          released: json['released']?.toString(),
          rating: json['rating']?.toString(),
          description: json['description']?.toString(),
          developers: devs,
          artworkCount: rawArtwork is List ? rawArtwork.length : null,
        );
        if (!mounted) return;
        if (details.id != id || !details.available) {
          setState(() => _error = context.t.missingRecord);
        } else {
          setState(() => _details = details);
        }
      }
    } on Object {
      if (mounted) setState(() => _error = context.t.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final results = _results;
    final details = _details;
    final isSteamGridDb = widget.provider == 'metadata-steamgriddb';

    return AlertDialog(
      backgroundColor: colors.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.hairline),
      ),
      title: Text(
        widget.title,
        style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 520,
        height: (MediaQuery.sizeOf(context).height * 0.52).clamp(240.0, 480.0),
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
                labelText: t.searchTitle,
                suffixIcon: IconButton(
                  tooltip: t.searchTitle,
                  onPressed: _busy || _query.text.trim().isEmpty
                      ? null
                      : () => _lookup(),
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: colors.statusError, fontSize: 13),
                ),
              ),
            if (details != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                '${details.id} · ${details.title}',
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (details.original != null && details.original!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    details.original!,
                    style: TextStyle(color: colors.muted),
                  ),
                ),
              if (details.developers.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    details.developers.join(', '),
                    style: TextStyle(color: colors.muted),
                  ),
                ),
              if (details.released != null || details.rating != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    [?details.released, ?details.rating].join(' · '),
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ),
              if (details.artworkCount != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    t.artworkCount(count: details.artworkCount!),
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ),
              if (details.description != null &&
                  details.description!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    details.description!,
                    style: TextStyle(color: colors.ink, height: 1.45),
                  ),
                ),
            ] else if (results != null) ...[
              if (results.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    t.noMatches,
                    style: TextStyle(color: colors.muted),
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final item in results)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title, style: TextStyle(color: colors.ink)),
                  subtitle: Text(
                    [item.id, ?item.released].join(' · '),
                    style: TextStyle(color: colors.muted, fontSize: 12.5),
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: colors.muted,
                  ),
                  onTap: _busy ? null : () => _lookup(id: item.id),
                ),
              if (_page > 1 || _more) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton(
                      onPressed: _busy || _page <= 1
                          ? null
                          : () => _lookup(page: _page - 1),
                      child: Text(t.previousPage),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        t.pageNumber(page: _page),
                        style: TextStyle(color: colors.muted, fontSize: 13),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy || !_more
                          ? null
                          : () => _lookup(page: _page + 1),
                      child: Text(t.nextPage),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.close),
        ),
        if (details != null && results != null)
          TextButton(
            onPressed: () => setState(() => _details = null),
            child: Text(t.back),
          ),
        if (!isSteamGridDb && details != null)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(details.id),
            child: Text(t.chooseMatch),
          ),
        if (isSteamGridDb && details != null)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(details.id),
            child: Text(t.reviewCover),
          ),
      ],
    );
  }
}
