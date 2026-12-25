import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'cover_picker.dart';
import 'metadata.dart';
import 'widgets.dart';

final _vndb = RegExp(r'^v[1-9][0-9]{0,9}$');

List<Json> parseMatches(String input) {
  final objects = jsonDecode(input);
  if (objects is! List || objects.isEmpty || objects.length > 2000) {
    throw const FormatException();
  }
  final ids = <String, String>{};
  return objects.map((item) {
    if (item is! Json ||
        item['folder'] is! String ||
        item.field('folder').trim().isEmpty ||
        !_vndb.hasMatch(item.field('vndbId'))) {
      throw const FormatException();
    }
    final folder = item.field('folder').replaceAll('\\', '/');
    final id = item.field('vndbId');
    if (folder.contains(':') ||
        folder
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        (ids[folder] ?? id) != id) {
      throw const FormatException();
    }
    ids[folder] = id;
    return <String, dynamic>{'folder': folder, 'vndbId': id};
  }).toList();
}

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({super.key});
  @override
  ConsumerState<LibraryView> createState() => _LibraryState();
}

class _LibraryState extends ConsumerState<LibraryView> {
  int offset = 0;
  String filter = '';

  Future<void> _scan() async {
    final result = await ref.read(backendProvider).execute(Operation.rescan);
    if (!mounted) return;
    setState(() => offset = 0);
    ref.invalidate(gamesProvider);
    notify(context, '${result.field('count', '0')} candidates scanned.');
  }

  Future<void> _import() async {
    final input = await prompt(
      context,
      t.console.importMatches,
      'Playnite matches (JSON)',
      hint: '[{"folder":"JP/Title","vndbId":"v123"}]',
      lines: 6,
      validate: (text) {
        try {
          parseMatches(text);
          return null;
        } on FormatException {
          return 'Use a list of objects with folder and vndbId fields.';
        }
      },
    );
    if (!mounted || input == null) return;
    final result = await ref.read(backendProvider).execute(Operation.import, {
      'matches': parseMatches(input),
    });
    if (!mounted) return;
    ref.invalidate(gamesProvider);
    ref.invalidate(detailsProvider);
    notify(context, '${result.field('count', '0')} matches imported.');
  }

  @override
  Widget build(BuildContext context) {
    final provider = gamesProvider(offset);
    return Pane(
      'Indexed games',
      actions: [
        ActionButton(
          t.console.importMatches,
          Icons.file_upload_outlined,
          _import,
        ),
        ActionButton(t.console.scan, Icons.manage_search, _scan, primary: true),
      ],
      children: [
        TextField(
          onChanged: (value) =>
              setState(() => filter = value.toLowerCase().trim()),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Filter this page by title or folder',
          ),
        ),
        const SizedBox(height: 18),
        Fetch(ref.watch(provider), () => ref.invalidate(provider), (games) {
          final visible = games
              .where(
                (g) => '${g.title} ${g.folder}'.toLowerCase().contains(filter),
              )
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (visible.isEmpty)
                Text(
                  games.isEmpty && offset == 0
                      ? 'No games indexed. Scan your library to get started.'
                      : t.console.empty,
                ),
              for (final entry in visible)
                RecordRow(
                  entry.title,
                  icon: Icons.book_outlined,
                  subtitle: '${entry.folder} / ${entry.executable}',
                  actions: [
                    OutlinedButton.icon(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _Details(entry),
                      ),
                      icon: const Icon(Icons.tune, size: 18),
                      label: const Text('Manage'),
                    ),
                  ],
                ),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Page ${offset ~/ 100 + 1} · ${visible.length} shown',
                    ),
                  ),
                  IconButton(
                    onPressed: offset > 0
                        ? () => setState(() => offset -= 100)
                        : null,
                    tooltip: 'Previous page',
                    icon: const Icon(Icons.chevron_left),
                  ),
                  IconButton(
                    onPressed: games.length == 100
                        ? () => setState(() => offset += 100)
                        : null,
                    tooltip: 'Next page',
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          );
        }),
      ],
    );
  }
}

class _Details extends ConsumerStatefulWidget {
  const _Details(this.entry);
  final LibraryEntry entry;
  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  late String title = widget.entry.title;
  int get id => widget.entry.id!;
  List<String>? patches;
  String? result;

  Future<void> _edit(bool match) async {
    final text = await prompt(
      context,
      match ? t.console.vndb : t.console.edit,
      match ? 'VNDB ID' : 'Title',
      initial: match ? null : title,
      hint: match ? 'v123' : null,
      validate: (s) =>
          match && !_vndb.hasMatch(s) ? 'Use v followed by digits.' : null,
    );
    if (!mounted || text == null) return;
    await _save(match, text);
  }

  Future<void> _searchVndb() async {
    final match = await showDialog<String>(
      context: context,
      builder: (_) => MetadataLookup(
        provider: 'metadata-vndb',
        name: t.console.findVndb,
        matchTitle: title,
      ),
    );
    if (match == null || !mounted || !_vndb.hasMatch(match)) return;
    await _save(true, match);
  }

  Future<void> _save(bool match, String text) async {
    await ref.read(backendProvider).execute(
      match ? Operation.match : Operation.override,
      {'id': id, (match ? 'vndbId' : 'title'): text},
    );
    if (!mounted) return;
    ref.invalidate(detailsProvider(id));
    ref.invalidate(gamesProvider);
    setState(() {
      if (!match) title = text;
      result = match ? 'VNDB match saved.' : 'Title updated.';
    });
  }

  Future<void> _patches() async {
    final response = await ref.read(backendProvider).execute(
      Operation.patches,
      {'id': id},
    );
    if (!mounted) return;
    setState(
      () => patches = (response['patches'] as List<dynamic>).cast<String>(),
    );
  }

  Future<void> _cover(Json? current, {bool refresh = false}) async {
    final game = refresh
        ? current?.field('game')
        : await showDialog<String>(
            context: context,
            builder: (_) => MetadataLookup(
              provider: 'metadata-steamgriddb',
              name: t.console.chooseCover,
              matchTitle: title,
            ),
          );
    if (!mounted || game == null || game.isEmpty) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => CoverPicker(
        entry: id,
        game: game,
        index: refresh ? current!['index'] as int : 0,
        version: current?.field('version'),
      ),
    );
    if (mounted && saved == true) _coverChanged();
  }

  Future<void> _removeCover(Json current) async {
    if (!await confirm(
          context,
          t.console.removeCover,
          t.console.removeCoverPrompt,
        ) ||
        !mounted) {
      return;
    }
    await ref.read(backendProvider).execute(Operation.removeCover, {
      'id': id,
      'version': current.field('version'),
    });
    if (mounted) _coverChanged();
  }

  void _coverChanged() {
    ref.invalidate(detailsProvider(id));
    setState(() => result = t.console.coverChanged);
  }

  Future<void> _compose(String patch) async {
    if (!await confirm(
          context,
          'Compose build',
          'Apply $patch to a new build of $title?',
        ) ||
        !mounted) {
      return;
    }
    final response = await ref.read(backendProvider).execute(
      Operation.compose,
      {'id': id, 'patch': patch},
    );
    if (mounted) {
      setState(() => result = response.field('message', 'Build composed.'));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
              ActionButton(
                t.console.edit,
                Icons.edit_outlined,
                () => _edit(false),
              ),
              ActionButton(t.console.vndb, Icons.link, () => _edit(true)),
              ActionButton(t.console.findVndb, Icons.search, _searchVndb),
              ActionButton(t.console.patch, Icons.layers_outlined, _patches),
            ],
          ),
          if (result != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(result!, style: const TextStyle(color: green)),
            ),
          if (patches != null) ...[
            const Divider(height: 28),
            if (patches!.isEmpty) const Text('No patches available.'),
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
                    ActionButton(
                      'Compose',
                      Icons.layers_outlined,
                      () => _compose(patch),
                    ),
                  ],
                ),
              ),
          ],
          const Divider(height: 28),
          Fetch(
            ref.watch(detailsProvider(id)),
            () => ref.invalidate(detailsProvider(id)),
            (payload) {
              final data = payload['metadata'] is Json
                  ? payload['metadata'] as Json
                  : payload;
              final cover = data['reviewedCover'] as Json?;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionButton(
                        t.console.chooseCover,
                        Icons.photo_library_outlined,
                        () => _cover(cover),
                      ),
                      if (cover != null) ...[
                        ActionButton(
                          t.console.refreshCover,
                          Icons.refresh,
                          () => _cover(cover, refresh: true),
                        ),
                        ActionButton(
                          t.console.removeCover,
                          Icons.delete_outline,
                          () => _removeCover(cover),
                          destructive: true,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'VNDB ID · ${data.field('id', widget.entry.vndbId ?? 'Unmatched')}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  for (final field in [
                    'title',
                    'original',
                    'developer',
                    'description',
                  ])
                    if (data.field(field).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(data.field(field)),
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
        child: Text(t.console.close),
      ),
    ],
  );
}
