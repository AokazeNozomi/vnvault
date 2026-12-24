import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/art.dart';
import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';
import '../launcher/launcher_view.dart';
import '../launcher/runtime.dart';
import '../launcher/steam_view.dart';
import '../settings/settings_controller.dart';
import 'details_view.dart';
import 'library_controller.dart';
import 'library_model.dart';

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({required this.installed, super.key});
  final bool installed;
  @override
  ConsumerState<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends ConsumerState<LibraryView> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  int _hostRevision = 0;
  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(settingsProvider);
    final grid = prefs.grid;
    final server = ref.watch(connectionProvider);
    final online = server.online;
    final value = ref.watch(libraryProvider);
    final catalog = value.asData?.value;
    final entries = Novel.forShelf(
      catalog?.novels.where(
            (n) =>
                (!widget.installed || n.installed) &&
                n.matches(_search.text, prefs),
          ) ??
          const <Novel>[],
    );
    final t = context.t;
    void changeLayout() => ref
        .read(settingsProvider.notifier)
        .update((current) => current.copyWith(grid: !current.grid));
    void clear() {
      _search.clear();
      setState(() {});
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.gameButtonY): changeLayout,
        if (_search.text.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.escape): clear,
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
              if (widget.installed &&
                  GameRuntime.supported &&
                  !server.runtime.private)
                IconButton(
                  tooltip: context.t.openSteam,
                  icon: const Icon(Icons.videogame_asset_rounded),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SteamLibrary(runtime: server.runtime),
                    ),
                  ),
                ),
              IconButton(
                tooltip: grid ? context.t.carousel : context.t.gridView,
                icon: Icon(
                  grid ? Icons.view_carousel_rounded : Icons.grid_view_rounded,
                ),
                onPressed: changeLayout,
              ),
              IconButton(
                tooltip: t.refresh,
                onPressed: catalog?.refreshing == true
                    ? null
                    : () {
                        setState(() => _hostRevision++);
                        ref.read(libraryProvider.notifier).refresh();
                      },
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            focusNode: _searchFocus,
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: t.search,
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: clear,
                      tooltip: t.close,
                    ),
            ),
          ),
          const SizedBox(height: 12),
          if (online && !widget.installed)
            ResumeStrip(
              key: ObjectKey(server),
              novels: catalog?.novels ?? const [],
              revision: _hostRevision,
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
                      onPressed: () => ref.invalidate(libraryProvider),
                      child: Text(t.retry),
                    ),
                  )
                : catalog == null
                ? const Center(child: CircularProgressIndicator())
                : entries.isEmpty
                ? Center(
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
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      Widget card(BuildContext context, int i) {
                        final novel = entries[i];
                        final poster = online
                            ? artwork(
                                novel.metadata['image'],
                                prefs,
                                small: grid,
                              )
                            : null;
                        return _Tile(
                          key: ValueKey(novel.id),
                          novel: novel,
                          autofocus: i == 0,
                          image: poster == null
                              ? null
                              : server.artwork.image(poster),
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => DetailsView(novel: novel),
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
    required this.autofocus,
    required this.image,
    required this.onPressed,
  });
  final Novel novel;
  final bool autofocus;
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
              left: 14,
              right: 14,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      shadows: [Shadow(blurRadius: 8)],
                    ),
                  ),
                  if (n.developer.isNotEmpty)
                    Text(
                      n.developer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: mist),
                    ),
                ],
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                autofocus: widget.autofocus,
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
