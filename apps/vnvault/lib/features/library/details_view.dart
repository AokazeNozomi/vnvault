import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/art.dart';
import '../../core/artwork_controls.dart';
import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';
import '../launcher/launcher_view.dart';
import '../settings/settings_controller.dart';
import 'library_controller.dart';
import 'library_model.dart';

class DetailsView extends ConsumerStatefulWidget {
  const DetailsView({required this.novel, super.key});
  final Novel novel;
  @override
  ConsumerState<DetailsView> createState() => _DetailsViewState();
}

class _DetailsViewState extends ConsumerState<DetailsView> {
  bool _failed = false;
  late Novel _selection = widget.novel;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final target = _selection;
    try {
      await ref.read(libraryProvider.notifier).details(target);
      if (mounted && _selection == target && _failed) {
        setState(() => _failed = false);
      }
    } on Object {
      if (mounted && _selection == target) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final prefs = ref.watch(settingsProvider);
    final connection = ref.watch(connectionProvider);
    final online = connection.online;
    final titles = ref.watch(libraryProvider).asData?.value.novels ?? <Novel>[];
    final novel =
        titles.where((e) => e.id == _selection.id).firstOrNull ?? _selection;
    final editions = titles
        .where((e) => e.editionKey == novel.editionKey)
        .toList();
    final meta = novel.metadata;
    final owned = {
      for (final n in titles)
        if (label(n.metadata['id']).isNotEmpty) n.metadata['id']: n,
    };
    final tags = novel.tags(prefs);
    final characters = novel.characters(prefs);
    final releases = objects(meta['releases']);
    final links = objects(meta['links']);
    final relations = objects(meta['relations']);
    final screenshots = online
        ? objects(meta['screenshots'])
              .map((item) => artwork(item, prefs))
              .whereType<Uri>()
              .toList()
        : <Uri>[];
    final poster = online ? artwork(meta['image'], prefs) : null;
    final reviewed = novel.reviewedCover(prefs);
    final cover = reviewed != null
        ? MemoryImage(reviewed)
        : poster == null
        ? null
        : connection.artwork.image(poster);
    String description(Object? value) {
      final text = label(value);
      if (prefs.spoiler == 2) return text;
      final spoiler = text.toLowerCase().indexOf('[spoiler');
      return spoiler < 0
          ? text
          : '${text.substring(0, spoiler)} ${t.spoilerHidden}';
    }

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 10),
      child: Text(title, style: Theme.of(context).textTheme.titleLarge),
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (novel.developer.isNotEmpty)
          Text(
            novel.developer,
            style: const TextStyle(color: accent, fontWeight: FontWeight.w600),
          ),
        Text(
          novel.title,
          style: Theme.of(context).textTheme.headlineLarge
              ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.6),
        ),
        if (label(meta['original']).isNotEmpty)
          Text(
            label(meta['original']),
            style: const TextStyle(color: mist, fontSize: 18),
          ),
        if (label(meta['romaji']).isNotEmpty &&
            meta['romaji'] != novel.title &&
            meta['romaji'] != meta['original'])
          Text(label(meta['romaji']), style: const TextStyle(color: mist)),
        if (meta['aliases'] case final List<Object?> aliases)
          Text(
            aliases
                .whereType<String>()
                .where((name) => name != meta['romaji'])
                .join(' · '),
            style: const TextStyle(color: mist),
          ),
        if (novel.publishers.isNotEmpty)
          Text(
            '${t.publishers} · ${novel.publishers}',
            style: const TextStyle(color: mist),
          ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            if (label(meta['released']).isNotEmpty)
              Text(label(meta['released'])),
            if (meta['rating'] case final num score) Text('★  $score / 100'),
            if (meta['length'] case final num length)
              Text(t.durationMinutes(length: length)),
            if (novel.installed)
              Text(t.downloaded, style: const TextStyle(color: accent)),
          ],
        ),
        const SizedBox(height: 18),
        if (editions.length > 1)
          DropdownButton<int>(
            isExpanded: true,
            value: novel.id,
            icon: const Icon(Icons.unfold_more),
            items: [
              for (final copy in editions)
                DropdownMenuItem(
                  value: copy.id,
                  child: Text(
                    '${t.editions} · ${copy.folder}${copy.installed ? ' · ${t.downloaded}' : ''}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) {
              if (id == null || id == novel.id) return;
              setState(() {
                _selection = editions.firstWhere((e) => e.id == id);
                _failed = false;
              });
              _load();
            },
          ),
        ArtworkControls(
          cover: cover,
          solid: prefs.solid,
          child: LauncherView(key: ValueKey(novel.id), novel: novel),
        ),
        if (_failed)
          TextButton(
            onPressed: _load,
            child: Text('${t.metadataMissing} · ${t.retry}'),
          ),
      ],
    );
    // The action buttons can all be disabled while the host responds.
    // Keep Back available in the scope even when no child has focus.
    return FocusScope(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent ||
            (event.logicalKey != LogicalKeyboardKey.gameButtonB &&
                event.logicalKey != LogicalKeyboardKey.escape)) {
          return KeyEventResult.ignored;
        }
        Navigator.of(context).maybePop();
        return KeyEventResult.handled;
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (cover != null)
              Image(
                image: cover,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              )
            else
              CustomPaint(painter: Dusk(seed: novel.id)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xdc0c1121), ink],
                  stops: [0, .63],
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.topLeft,
                    child: TextButton.icon(
                      autofocus: !online && !novel.installed,
                      onPressed: Navigator.of(context).maybePop,
                      label: Text(t.back),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 60),
                      children: [
                        LayoutBuilder(
                          builder: (context, box) => box.maxWidth < 590
                              ? heading
                              : Row(
                                  children: [
                                    SizedBox(
                                      width: 202,
                                      height: 274,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(20),
                                        child: Cover(
                                          id: novel.id,
                                          image: cover,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 32),
                                    Expanded(child: heading),
                                  ],
                                ),
                        ),
                        if (label(meta['description']).isNotEmpty) ...[
                          section(t.details),
                          SelectableText(
                            description(meta['description']),
                            style: const TextStyle(fontSize: 16, height: 1.55),
                          ),
                        ],
                        if (tags.isNotEmpty) ...[
                          section(context.t.tags),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final tag in tags)
                                Chip(
                                  label: Text(
                                    [
                                      label(tag['name']),
                                      if (tag['rating'] is num) tag['rating'],
                                    ].join(' · '),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (screenshots.isNotEmpty) ...[
                          section(context.t.screenshots),
                          SizedBox(
                            height: 160,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: screenshots.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 14),
                              itemBuilder: (context, i) {
                                final image = connection.artwork.image(
                                  screenshots[i],
                                );
                                return InkWell(
                                  onTap: () => showDialog<void>(
                                    context: context,
                                    builder: (context) => Dialog(
                                      child: InteractiveViewer(
                                        child: Image(
                                          image: image,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) =>
                                              const Icon(Icons.broken_image),
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image(
                                      image: image,
                                      width: 260,
                                      fit: BoxFit.cover,
                                      semanticLabel: t.numberedScreenshot(
                                        number: i + 1,
                                      ),
                                      errorBuilder: (_, _, _) =>
                                          const Icon(Icons.broken_image),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                        if (characters.isNotEmpty) ...[
                          section(context.t.characters),
                          for (final c in characters)
                            ExpansionTile(
                              title: Text(label(c['name'])),
                              subtitle: Text(
                                [
                                  label(c['role']),
                                  names(c['voices']),
                                ].where((s) => s.isNotEmpty).join(' · '),
                              ),
                              leading:
                                  online &&
                                      artwork(c['image'], prefs, small: true) !=
                                          null
                                  ? Image(
                                      image: connection.artwork.image(
                                        artwork(
                                          c['image'],
                                          prefs,
                                          small: true,
                                        )!,
                                      ),
                                      width: 50,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          const Icon(Icons.person_outline),
                                    )
                                  : null,
                              expandedCrossAxisAlignment:
                                  CrossAxisAlignment.start,
                              childrenPadding: const EdgeInsets.all(16),
                              children: [
                                Text(description(c['description'])),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    for (final trait in objects(c['traits']))
                                      if (permitted(trait, prefs))
                                        Chip(label: Text(label(trait['name']))),
                                  ],
                                ),
                              ],
                            ),
                        ],
                        if (releases.isNotEmpty) ...[
                          section(context.t.releases),
                          for (final r in releases)
                            ListTile(
                              leading: Icon(
                                r['patch'] == true
                                    ? Icons.extension_rounded
                                    : Icons.album_outlined,
                              ),
                              title: Text(label(r['title'])),
                              subtitle: Text(
                                [
                                  label(r['released']),
                                  names(r['producers']),
                                ].where((x) => x.isNotEmpty).join(' · '),
                              ),
                            ),
                        ],
                        if (relations.isNotEmpty) ...[
                          section(context.t.relations),
                          for (final relation in relations)
                            ListTile(
                              title: Text(label(relation['title'])),
                              subtitle: Text(label(relation['relation'])),
                              trailing: owned[relation['id']] == null
                                  ? null
                                  : const Icon(Icons.chevron_right_rounded),
                              onTap: owned[relation['id']] == null
                                  ? null
                                  : () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => DetailsView(
                                          novel: owned[relation['id']]!,
                                        ),
                                      ),
                                    ),
                            ),
                        ],
                        if (links.isNotEmpty) ...[
                          section(context.t.links),
                          for (final link in links)
                            ListTile(
                              title: Text(label(link['label'])),
                              subtitle: SelectableText(label(link['url'])),
                            ),
                        ],
                        if (meta.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 26),
                            child: Text(
                              novel.folder,
                              style: const TextStyle(color: mist),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
