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
import 'details_view.dart';
import 'library_controller.dart';
import 'library_model.dart';

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({
    required this.installed,
    this.topBanner,
    this.onOpenSteam,
    this.detailsBuilder,
    super.key,
  });
  final bool installed;
  final Widget Function(BuildContext context, List<Novel> novels, int revision)?
  topBanner;
  final VoidCallback? onOpenSteam;
  final Widget Function(BuildContext context, Novel novel)? detailsBuilder;
  @override
  ConsumerState<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends ConsumerState<LibraryView> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _firstResult = FocusNode();
  final _scroll = ScrollController();
  int _hostRevision = 0;
  List<Novel>? _cachedNovels;
  String? _cachedQuery;
  bool? _cachedInstalled;
  ({int spoiler, bool content, bool technical, bool sensitive})?
  _cachedFilterKey;
  List<Novel> _cachedEntries = const [];

  List<Novel> _filteredEntries(
    List<Novel>? novels,
    Preferences prefs,
    ({int spoiler, bool content, bool technical, bool sensitive}) filterKey,
  ) {
    final query = _search.text;
    if (identical(_cachedNovels, novels) &&
        _cachedQuery == query &&
        _cachedInstalled == widget.installed &&
        _cachedFilterKey == filterKey) {
      return _cachedEntries;
    }
    _cachedNovels = novels;
    _cachedQuery = query;
    _cachedInstalled = widget.installed;
    _cachedFilterKey = filterKey;
    return _cachedEntries = Novel.forShelf(
      novels?.where(
            (n) => (!widget.installed || n.installed) && n.matches(query, prefs),
          ) ??
          const <Novel>[],
    );
  }
  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _firstResult.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  void _results() {
    if (_firstResult.context != null) {
      _firstResult.requestFocus();
    } else if (_scroll.hasClients) {
      // A scrolled shelf may have disposed the first tile.
      _searchFocus.focusInDirection(TraversalDirection.down);
    } else if (_search.text.isEmpty) {
      _searchFocus.focusInDirection(TraversalDirection.up);
    } else {
      _searchFocus.requestFocus();
    }
  }

  void _clear() {
    _search.clear();
    _filter();
    // The first tile may not exist until the empty search rebuilds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) _results();
    });
  }

  @override
  Widget build(BuildContext context) {
    final selectedPrefs = ref.watch(
      settingsProvider.select(
        (p) => (
          grid: p.grid,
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
      grid: selectedPrefs.grid,
      solid: selectedPrefs.solid,
      spoiler: selectedPrefs.spoiler,
      sexual: selectedPrefs.sexual,
      violence: selectedPrefs.violence,
      content: selectedPrefs.content,
      technical: selectedPrefs.technical,
      sensitive: selectedPrefs.sensitive,
    );
    final filterKey = (
      spoiler: selectedPrefs.spoiler,
      content: selectedPrefs.content,
      technical: selectedPrefs.technical,
      sensitive: selectedPrefs.sensitive,
    );
    final grid = selectedPrefs.grid;
    final server = ref.watch(connectionProvider);
    final online = server.online;
    final value = ref.watch(libraryProvider);
    final catalog = value.asData?.value;
    final entries = _filteredEntries(catalog?.novels, prefs, filterKey);
    final t = context.t;
    void changeLayout() => ref
        .read(settingsProvider.notifier)
        .update((current) => current.copyWith(grid: !current.grid));
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.gameButtonX):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.gameButtonY): changeLayout,
        if (_search.text.isNotEmpty) ...{
          const SingleActivator(LogicalKeyboardKey.escape): _clear,
          const SingleActivator(LogicalKeyboardKey.gameButtonB): _clear,
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.installed ? t.installed : t.library,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1,
                  ),
                ),
              ),
              if (catalog != null)
                Text(
                  '${entries.length}',
                  style: const TextStyle(color: mist, fontSize: 17),
                ),
              const SizedBox(width: 10),
              if (widget.installed && widget.onOpenSteam != null) ...[
                FocusableGlassButton(
                  tooltip: context.t.openSteam,
                  height: 40,
                  width: 40,
                  shape: const LiquidOval(),
                  icon: const Icon(Icons.videogame_asset_rounded),
                  onPressed: widget.onOpenSteam,
                ),
                const SizedBox(width: 8),
              ],
              FocusableGlassButton(
                tooltip: grid ? context.t.carousel : context.t.gridView,
                height: 40,
                width: 40,
                shape: const LiquidOval(),
                icon: Icon(
                  grid ? Icons.view_carousel_rounded : Icons.grid_view_rounded,
                ),
                onPressed: changeLayout,
              ),
              const SizedBox(width: 8),
              FocusableGlassButton(
                tooltip: t.refresh,
                height: 40,
                width: 40,
                shape: const LiquidOval(),
                enabled: catalog?.refreshing != true,
                onPressed: catalog?.refreshing == true
                    ? null
                    : () {
                        setState(() => _hostRevision++);
                        ref
                            .read(libraryProvider.notifier)
                            .refresh(metadataRefresh: true);
                      },
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder(
            valueListenable: _search,
            builder: (context, value, field) => CallbackShortcuts(
              bindings: {
                // Committing an IME candidate can change just the composing
                // range. Keep the arrows and Enter available until then.
                if (value.composing.isCollapsed) ...{
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _searchFocus.focusInDirection(TraversalDirection.up),
                  const SingleActivator(LogicalKeyboardKey.arrowDown): _results,
                  const SingleActivator(LogicalKeyboardKey.enter): _results,
                },
                const SingleActivator(LogicalKeyboardKey.gameButtonA): _results,
                const SingleActivator(LogicalKeyboardKey.escape): _clear,
                const SingleActivator(LogicalKeyboardKey.gameButtonB): _clear,
              },
              child: field!,
            ),
            child: GlassSearchBar(
              focusNode: _searchFocus,
              controller: _search,
              placeholder: t.search,
              onChanged: (_) => _filter(),
              onSubmitted: (_) => _results(),
            ),
          ),
          const SizedBox(height: 12),
          if (online && !widget.installed && widget.topBanner != null)
            widget.topBanner!(
              context,
              catalog?.novels ?? const [],
              _hostRevision,
            ),
          if (catalog?.stale == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                online ? context.t.refreshFailed : context.t.offlineLibrary,
                style: const TextStyle(color: mist),
              ),
            ),
          SizedBox(
            height: 2,
            child: catalog?.refreshing == true
                ? const LinearProgressIndicator()
                : null,
          ),
          Expanded(
            child: value.hasError
                ? Center(
                    child: TextButton(
                      autofocus: true,
                      onPressed: () => ref.invalidate(libraryProvider),
                      child: Text(t.retry),
                    ),
                  )
                : catalog == null
                ? const Center(child: CircularProgressIndicator())
                : entries.isEmpty
                ? Focus(
                    // Keep library shortcuts working without occupying a
                    // tile's initial focus when the first sync completes.
                    autofocus: true,
                    skipTraversal: true,
                    child: Center(
                      child: Text(
                        catalog.refreshing
                            ? context.t.syncingLibrary
                            : _search.text.isNotEmpty
                            ? context.t.noMatches
                            : widget.installed
                            ? context.t.nothingInstalled
                            : context.t.emptyLibrary,
                        style: const TextStyle(color: mist),
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      Widget card(BuildContext context, int i) {
                        final novel = entries[i];
                        return _Tile(
                          key: ValueKey(novel.id),
                          novel: novel,
                          solid: prefs.solid,
                          focusNode: i == 0 ? _firstResult : null,
                          image: resolveNovelCover(
                            novel,
                            prefs,
                            online: online,
                            resolveRemote: (url) => server.artwork.image(url),
                            small: grid,
                          ),
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (context) =>
                                    widget.detailsBuilder?.call(
                                      context,
                                      novel,
                                    ) ??
                                    DetailsView(novel: novel),
                              ),
                            );
                            if (mounted && online && !widget.installed) {
                              setState(() => _hostRevision++);
                            }
                          },
                        );
                      }

                      if (grid) {
                        return GridView.builder(
                          key: const PageStorageKey('grid'),
                          controller: _scroll,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 228,
                                childAspectRatio: .69,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                              ),
                          itemCount: entries.length,
                          itemBuilder: card,
                        );
                      }
                      return Center(
                        child: SizedBox(
                          height: box.maxHeight.clamp(0, 520).toDouble(),
                          child: ListView.separated(
                            key: const PageStorageKey('carousel'),
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: entries.length,
                            itemBuilder: (context, i) => AspectRatio(
                              aspectRatio: .68,
                              child: card(context, i),
                            ),
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 14),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile({
    super.key,
    required this.novel,
    required this.solid,
    required this.focusNode,
    required this.image,
    required this.onPressed,
  });
  final Novel novel;
  final bool solid;
  final FocusNode? focusNode;
  final ImageProvider? image;
  final VoidCallback onPressed;
  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _focus = false;
  @override
  Widget build(BuildContext context) {
    final n = widget.novel;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(
          color: _focus ? accent : Colors.white12,
          width: _focus ? 3 : 1,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Cover(id: n.id, image: widget.image),
            if (n.installed)
              Positioned(
                top: 12,
                right: 12,
                child: Tooltip(
                  message: context.t.downloaded,
                  child: const CircleAvatar(
                    backgroundColor: ink,
                    radius: 14,
                    child: Icon(Icons.check, size: 18, color: accent),
                  ),
                ),
              ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: GlassContainer(
                // Keep tile captions shader-free to avoid nesting refractive
                // glass layers across scrolling library shelves.
                surfaceStyle: GlassSurfaceStyle.solid,
                shape: const LiquidRoundedSuperellipse(borderRadius: 14),
                tintColor: widget.solid
                    ? const Color(0xEC0A0F1E)
                    : const Color(0xB80E162B),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    if (n.developer.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        n.developer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: mist, fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                focusNode: widget.focusNode,
                autofocus: widget.focusNode != null,
                onTap: widget.onPressed,
                onFocusChange: (focus) {
                  if (mounted) setState(() => _focus = focus);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
