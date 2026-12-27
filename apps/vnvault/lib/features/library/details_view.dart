import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/preferences.dart';
import '../../i18n/strings.g.dart';
import '../../ui/art.dart';
import '../../ui/glass_controls.dart';
import '../connections/connection_controller.dart';
import '../settings/settings_controller.dart';
import 'artwork_controls_view.dart';
import 'library_controller.dart';
import 'library_model.dart';

typedef NovelActionsBuilder = Widget Function(
  BuildContext context,
  Novel novel,
);

final class _DetailsSlice {
  const _DetailsSlice(this.novel, this.editions);
  final Novel novel;
  final List<Novel> editions;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _DetailsSlice ||
        !identical(novel, other.novel) ||
        editions.length != other.editions.length) {
      return false;
    }
    for (var i = 0; i < editions.length; i++) {
      if (!identical(editions[i], other.editions[i])) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    identityHashCode(novel),
    Object.hashAll(editions.map(identityHashCode)),
  );
}

final class _OwnedRelations {
  const _OwnedRelations(this.byId);
  final Map<String, Novel> byId;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _OwnedRelations || byId.length != other.byId.length) {
      return false;
    }
    for (final entry in byId.entries) {
      if (!identical(other.byId[entry.key], entry.value)) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(
    byId.entries.map((e) => Object.hash(e.key, identityHashCode(e.value))),
  );
}

class DetailsView extends ConsumerStatefulWidget {
  const DetailsView({required this.novel, this.actionsBuilder, super.key});
  final Novel novel;
  final NovelActionsBuilder? actionsBuilder;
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

  void _selectEdition(Novel edition) {
    setState(() {
      _selection = edition;
      _failed = false;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final selectedPrefs = ref.watch(
      settingsProvider.select(
        (p) => (
          solid: p.solid,
          spoiler: p.spoiler,
          sexual: p.sexual,
          violence: p.violence,
          content: p.content,
          technical: p.technical,
          sensitive: p.sensitive,
        ),
      ),
    );
    final prefs = Preferences(
      solid: selectedPrefs.solid,
      spoiler: selectedPrefs.spoiler,
      sexual: selectedPrefs.sexual,
      violence: selectedPrefs.violence,
      content: selectedPrefs.content,
      technical: selectedPrefs.technical,
      sensitive: selectedPrefs.sensitive,
    );
    final connection = ref.watch(connectionProvider);
    final online = connection.online;
    final selected = _selection;
    final slice = ref.watch(
      libraryProvider.select((value) {
        final titles = value.asData?.value.novels ?? const <Novel>[];
        final current =
            titles.where((e) => e.id == selected.id).firstOrNull ?? selected;
        final editions = titles
            .where((e) => e.editionKey == current.editionKey)
            .toList();
        return _DetailsSlice(current, editions);
      }),
    );
    final novel = slice.novel;
    final editions = slice.editions;
    final meta = novel.metadata;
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
    final cover = resolveNovelCover(
      novel,
      prefs,
      online: online,
      resolveRemote: (url) => connection.artwork.image(url),
    );

    final heading = _DetailsHeader(
      novel: novel,
      editions: editions,
      cover: cover,
      solid: prefs.solid,
      failed: _failed,
      actionsBuilder: widget.actionsBuilder,
      onSelectEdition: _selectEdition,
      onRetry: _load,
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
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: FocusableGlassButton(
                        autofocus: !online && !novel.installed,
                        style: GlassButtonStyle.plain,
                        height: 38,
                        onPressed: Navigator.of(context).maybePop,
                        label: t.back,
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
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
                        if (label(meta['description']).isNotEmpty)
                          _DescriptionSection(
                            text: visibleDescription(
                              meta['description'],
                              prefs,
                              t.spoilerHidden,
                            ),
                          ),
                        if (tags.isNotEmpty) _TagsSection(tags: tags),
                        if (screenshots.isNotEmpty)
                          _ScreenshotsSection(
                            screenshots: screenshots,
                            resolveImage: (url) =>
                                connection.artwork.image(url),
                          ),
                        if (characters.isNotEmpty)
                          _CharactersSection(
                            characters: characters,
                            prefs: prefs,
                            online: online,
                            resolveImage: (url) =>
                                connection.artwork.image(url),
                          ),
                        if (releases.isNotEmpty)
                          _ReleasesSection(releases: releases),
                        if (relations.isNotEmpty)
                          _RelationsSection(
                            relations: relations,
                            actionsBuilder: widget.actionsBuilder,
                          ),
                        if (links.isNotEmpty) _LinksSection(links: links),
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

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GlassGroupedSection(
    margin: const EdgeInsets.only(top: 18),
    borderRadius: 22,
    surfaceStyle: GlassSurfaceStyle.solid,
    header: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
    ),
    children: [
      for (final child in children)
        Material(type: MaterialType.transparency, child: child),
    ],
  );
}

class _DetailsHeader extends StatelessWidget {
  const _DetailsHeader({
    required this.novel,
    required this.editions,
    required this.cover,
    required this.solid,
    required this.failed,
    required this.actionsBuilder,
    required this.onSelectEdition,
    required this.onRetry,
  });

  final Novel novel;
  final List<Novel> editions;
  final ImageProvider? cover;
  final bool solid;
  final bool failed;
  final NovelActionsBuilder? actionsBuilder;
  final ValueChanged<Novel> onSelectEdition;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final meta = novel.metadata;
    final original = label(meta['original']);
    final romaji = label(meta['romaji']);
    final alternateTitles = novel.alternateTitles;
    final selectedEditionId = editions.any((copy) => copy.id == novel.id)
        ? novel.id
        : editions.isNotEmpty
        ? editions.first.id
        : null;
    return Column(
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
        if (original.isNotEmpty && original != novel.title.trim())
          Text(original, style: const TextStyle(color: mist, fontSize: 18)),
        if (romaji.isNotEmpty &&
            romaji != novel.title.trim() &&
            romaji != original)
          Text(romaji, style: const TextStyle(color: mist)),
        if (alternateTitles.isNotEmpty)
          Text(alternateTitles, style: const TextStyle(color: mist)),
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
        if (editions.length > 1 && selectedEditionId != null)
          DropdownButton<int>(
            isExpanded: true,
            value: selectedEditionId,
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
              if (id == null || id == selectedEditionId) return;
              onSelectEdition(editions.firstWhere((e) => e.id == id));
            },
          ),
        ArtworkControls(
          cover: cover,
          solid: solid,
          child:
              actionsBuilder?.call(context, novel) ?? const SizedBox.shrink(),
        ),
        if (failed)
          TextButton(
            onPressed: onRetry,
            child: Text('${t.metadataMissing} · ${t.retry}'),
          ),
      ],
    );
  }
}

class _DescriptionSection extends StatelessWidget {
  const _DescriptionSection({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => _SectionCard(
    title: context.t.details,
    children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: SelectableText(
          text,
          style: const TextStyle(fontSize: 16, height: 1.55),
        ),
      ),
    ],
  );
}

class _TagsSection extends StatelessWidget {
  const _TagsSection({required this.tags});
  final List<Fields> tags;

  @override
  Widget build(BuildContext context) => _SectionCard(
    title: context.t.tags,
    children: [
      Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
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
      ),
    ],
  );
}

class _ScreenshotsSection extends StatelessWidget {
  const _ScreenshotsSection({
    required this.screenshots,
    required this.resolveImage,
  });
  final List<Uri> screenshots;
  final ImageProvider Function(Uri url) resolveImage;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return _SectionCard(
      title: t.screenshots,
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: SizedBox(
            height: 160,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: screenshots.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) {
                final image = resolveImage(screenshots[i]);
                return InkWell(
                  onTap: () => GlassDialog.show<void>(
                    context: context,
                    maxWidth: MediaQuery.sizeOf(context).width * 0.9,
                    borderRadius: 28,
                    content: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
                      ),
                      child: InteractiveViewer(
                        child: Image(
                          image: image,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.broken_image),
                        ),
                      ),
                    ),
                    actions: [
                      GlassDialogAction(
                        label: t.close,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image(
                      image: image,
                      width: 260,
                      fit: BoxFit.cover,
                      semanticLabel: t.numberedScreenshot(number: i + 1),
                      errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _CharactersSection extends StatelessWidget {
  const _CharactersSection({
    required this.characters,
    required this.prefs,
    required this.online,
    required this.resolveImage,
  });
  final List<Fields> characters;
  final Preferences prefs;
  final bool online;
  final ImageProvider Function(Uri url) resolveImage;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return _SectionCard(
      title: t.characters,
      children: [
        for (final c in characters) ...[
          Builder(
            builder: (context) {
              final avatar = online
                  ? artwork(c['image'], prefs, small: true)
                  : null;
              return ExpansionTile(
                title: Text(label(c['name'])),
                subtitle: Text(
                  [
                    label(c['role']),
                    names(c['voices']),
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
                leading: avatar != null
                    ? Image(
                        image: resolveImage(avatar),
                        width: 50,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.person_outline),
                      )
                    : null,
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                childrenPadding: const EdgeInsets.all(16),
                children: [
                  Text(
                    visibleDescription(
                      c['description'],
                      prefs,
                      t.spoilerHidden,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final trait in objects(c['traits']))
                        if (permitted(trait, prefs))
                          Chip(label: Text(label(trait['name']))),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _ReleasesSection extends StatelessWidget {
  const _ReleasesSection({required this.releases});
  final List<Fields> releases;

  @override
  Widget build(BuildContext context) => _SectionCard(
    title: context.t.releases,
    children: [
      for (final r in releases)
        ListTile(
          leading: Icon(
            r['patch'] == true ? Icons.extension_rounded : Icons.album_outlined,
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
  );
}

class _RelationsSection extends ConsumerWidget {
  const _RelationsSection({
    required this.relations,
    required this.actionsBuilder,
  });
  final List<Fields> relations;
  final NovelActionsBuilder? actionsBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final relationIds = {
      for (final relation in relations)
        if (label(relation['id']) case final id when id.isNotEmpty) id,
    };
    final owned = ref
        .watch(
          libraryProvider.select((value) {
            final titles = value.asData?.value.novels ?? const <Novel>[];
            return _OwnedRelations({
              for (final n in titles)
                if (label(n.metadata['id']) case final id
                    when relationIds.contains(id))
                  id: n,
            });
          }),
        )
        .byId;
    return _SectionCard(
      title: context.t.relations,
      children: [
        for (final relation in relations)
          Builder(
            builder: (context) {
              final target = owned[label(relation['id'])];
              return ListTile(
                title: Text(label(relation['title'])),
                subtitle: Text(label(relation['relation'])),
                trailing: target == null
                    ? null
                    : const Icon(Icons.chevron_right_rounded),
                onTap: target == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DetailsView(
                            novel: target,
                            actionsBuilder: actionsBuilder,
                          ),
                        ),
                      ),
              );
            },
          ),
      ],
    );
  }
}

class _LinksSection extends StatelessWidget {
  const _LinksSection({required this.links});
  final List<Fields> links;

  @override
  Widget build(BuildContext context) => _SectionCard(
    title: context.t.links,
    children: [
      for (final link in links)
        ListTile(
          title: Text(label(link['label'])),
          subtitle: SelectableText(label(link['url'])),
        ),
    ],
  );
}
