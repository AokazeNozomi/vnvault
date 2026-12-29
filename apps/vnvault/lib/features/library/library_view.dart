import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart' show defaultStoreAccountId;

import '../../core/local_workspace_database.dart';
import '../../core/platform.dart';
import '../../core/preferences.dart';
import '../../core/session_providers.dart';
import '../../core/shelf_entry.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/art.dart';
import '../connections/connection_controller.dart';
import '../downloads/downloads_controller.dart';
import '../downloads/downloads_model.dart';
import '../settings/settings_controller.dart';
import '../stores/stores_controller.dart';
import '../stores/stores_model.dart';
import '../work/work_controller.dart';
import 'add_game_dialog.dart';
import 'artwork_controls_view.dart';
import 'details_view.dart';
import 'library_controller.dart';
import 'library_model.dart';
import 'local_game_files.dart';

/// Identifies which source slice the Library shelf is currently displaying.
sealed class ShelfSource {
  const ShelfSource();

  String get id;
}

final class AllGamesSource extends ShelfSource {
  const AllGamesSource();

  @override
  String get id => 'all';
}

final class InstalledSource extends ShelfSource {
  const InstalledSource();

  @override
  String get id => 'installed';
}

final class ServerSource extends ShelfSource {
  const ServerSource();

  @override
  String get id => 'server';
}

final class StoreSource extends ShelfSource {
  const StoreSource({required this.storeId, required this.name});

  final String storeId;
  final String name;

  @override
  String get id => 'store:$storeId';

  @override
  bool operator ==(Object other) =>
      other is StoreSource && other.storeId == storeId && other.name == name;

  @override
  int get hashCode => Object.hash(storeId, name);
}

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({
    this.installed = false,
    this.source,
    this.sourceStrip,
    this.scrollToTopRevision = 0,
    this.topBanner,
    this.onOpenSteam,
    this.detailsBuilder,
    super.key,
  });

  final bool installed;
  final ShelfSource? source;
  final Widget? sourceStrip;
  final int scrollToTopRevision;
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
  String? _selectedAccount;
  bool _showHidden = false;
  StreamSubscription<List<LocalGame>>? _localSub;
  LocalWorkspaceDatabase? _boundLocalDb;
  List<LocalGame> _localGames = const [];

  ShelfSource get _activeSource =>
      widget.source ??
      (widget.installed ? const InstalledSource() : const AllGamesSource());

  @override
  void initState() {
    super.initState();
    _maybeLoadStore();
  }

  @override
  void didUpdateWidget(LibraryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _selectedAccount = null;
      _showHidden = false;
      _maybeLoadStore();
    }
    if (oldWidget.scrollToTopRevision != widget.scrollToTopRevision &&
        _scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _maybeLoadStore() {
    final source = _activeSource;
    if (source is! StoreSource) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final hasServer = ref.read(hasServerConnectionProvider);
      final isAdmin = ref.read(isAdminProvider);
      if (hasServer && isAdmin) {
        unawaited(
          ref.read(storesControllerProvider.notifier).selectStore(source.storeId),
        );
      }
    });
  }

  void _bindLocalDb(LocalWorkspaceDatabase? db) {
    if (identical(_boundLocalDb, db)) return;
    unawaited(_localSub?.cancel());
    _localSub = null;
    _boundLocalDb = db;
    _localGames = const [];
    if (db == null) return;
    _localSub = db.watchGames().listen(
      (rows) {
        if (mounted) setState(() => _localGames = rows);
      },
      onError: (Object _) {
        // Ignore teardown errors when closing workspace database.
      },
    );
  }

  @override
  void dispose() {
    unawaited(_localSub?.cancel());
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) _results();
    });
  }

  Future<void> _pullRefresh() async {
    final source = _activeSource;
    final hasServer = ref.read(hasServerConnectionProvider);
    if (!hasServer) return;
    if (source is StoreSource) {
      await ref
          .read(storesControllerProvider.notifier)
          .refresh(source.storeId, sync: true, account: _selectedAccount);
      return;
    }
    setState(() => _hostRevision++);
    await ref.read(libraryProvider.notifier).refresh(metadataRefresh: true);
  }

  bool _matchesQuery(String title, String subtitle, String query) {
    final terms = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty);
    if (terms.isEmpty) return true;
    final hay = '$title $subtitle'.toLowerCase();
    return terms.every(
      (term) => term.startsWith('-') && term.length > 1
          ? !hay.contains(term.substring(1))
          : hay.contains(term),
    );
  }

  List<_ShelfDisplayItem> _composeItems({
    required ShelfSource source,
    required List<Novel> serverNovels,
    required StoresState? storesState,
    required StoreCatalogSlice? storeSlice,
    required LinkedStore? linkedStore,
    required Preferences prefs,
    required String query,
    required LibraryConnection? server,
    required bool isAdmin,
    required bool grid,
    Map<String, AdminJob> activeStoreJobs = const {},
    ({int? active, double? progress})? localTransfer,
  }) {
    final online = server?.online == true;
    final items = <_ShelfDisplayItem>[];

    if (source is AllGamesSource || source is ServerSource) {
      final existingStoreKeys = <String>{};
      final existingManagedTitles = <String>{};
      for (final novel in serverNovels) {
        final rawStoreCover = novel.metadata['storeCover'];
        if (rawStoreCover is Fields) {
          final store = rawStoreCover['store'];
          final productId = rawStoreCover['productId'];
          if (store is String &&
              store.isNotEmpty &&
              productId is String &&
              productId.isNotEmpty) {
            final rawAccount = rawStoreCover['account'];
            final account = rawAccount is String && rawAccount.isNotEmpty
                ? rawAccount
                : defaultStoreAccountId;
            existingStoreKeys.add('$store:$account:$productId');
          }
        }
        if (novel.folder.startsWith('managed/')) {
          existingManagedTitles.add(novel.title.toLowerCase());
        }
      }
      final seenPendingKeys = <String>{};
      for (final job in activeStoreJobs.values) {
        final store = job.store;
        final productId = job.productId;
        if (store == null || productId == null) continue;
        final account = job.account ?? defaultStoreAccountId;
        final key = '$store:$account:$productId';
        if (!seenPendingKeys.add(key) || existingStoreKeys.contains(key)) {
          continue;
        }
        if (job.importing &&
            job.title != null &&
            existingManagedTitles.contains(job.title!.trim().toLowerCase())) {
          continue;
        }
        final loadedEntry = storesState
            ?.catalogFor(store)
            .items
            .where((i) => i.accountId == account && i.productId == productId)
            .firstOrNull;
        final entry =
            loadedEntry ??
            StoreShelfEntry(
              storeId: store,
              accountId: account,
              productId: productId,
              title: job.title ?? productId,
              coverUrl: server == null
                  ? null
                  : job.storeCoverUri(server.webOrigin)?.toString(),
              owned: true,
              installed: false,
              hidden: false,
              snapshot: '',
              metadata: const {},
            );
        final subtitle = job.shelfSubtitle(context.t);
        if (!_matchesQuery(entry.title, subtitle, query)) continue;
        ImageProvider? image;
        if (isAdmin && online && server != null && entry.coverUrl != null) {
          final uri = Uri.tryParse(entry.coverUrl!);
          if (uri != null) {
            image = server.artwork.image(
              uri,
              cacheKey: entry.snapshot.isNotEmpty ? entry.snapshot : job.id,
            );
          }
        }
        items.add(
          _ShelfDisplayItem(
            entry: entry,
            subtitle: subtitle,
            image: image,
            isDownloading: true,
            downloadProgress: job.state == 'queued'
                ? 0
                : job.importing
                ? null
                : job.effectiveProgress,
            isCancelling: job.state == 'cancelling',
          ),
        );
      }
    }

    final localById = <int, LocalGame>{
      for (final game in _localGames) game.id: game,
    };

    if (source is AllGamesSource || source is InstalledSource) {
      for (final game in _localGames) {
        if (!_matchesQuery(game.title, 'Installed', query)) continue;
        final entry = LocalShelfEntry(
          id: game.id,
          title: game.title,
          folderPath: game.folderPath,
          executablePath: game.executablePath,
          coverPath: game.coverPath,
          steamAppId: game.steamAppId,
          addedAt: game.addedAt,
          lastPlayedAt: game.lastPlayedAt,
        );
        items.add(
          _ShelfDisplayItem(
            entry: entry,
            subtitle: context.t.installed,
            image: localFileImage(game.coverPath),
            localGame: localById[game.id],
          ),
        );
      }
    }

    if (source is AllGamesSource ||
        source is InstalledSource ||
        source is ServerSource) {
      final filteredNovels = Novel.forShelf(
        serverNovels.where(
          (n) =>
              (source is! InstalledSource || n.installed) &&
              n.matches(query, prefs),
        ),
      );
      for (final novel in filteredNovels) {
        final entry = ServerShelfEntry(
          entryId: novel.id,
          title: novel.title,
          folder: novel.folder,
          installed: novel.installed,
          metadata: novel.metadata,
        );
        final transferActive = localTransfer?.active == novel.id;
        items.add(
          _ShelfDisplayItem(
            entry: entry,
            subtitle: novel.developer.isNotEmpty
                ? novel.developer
                : novel.installed
                ? context.t.installed
                : context.t.server,
            image: server == null
                ? null
                : resolveNovelCover(
                    novel,
                    prefs,
                    online: online,
                    proxyOrigin: server.webOrigin,
                    resolveRemote: (url) => server.artwork.image(
                      url,
                      cacheKey: novelCoverCacheKey(novel),
                    ),
                    small: grid,
                  ),
            novel: novel,
            isDownloading: transferActive,
            downloadProgress: transferActive ? localTransfer?.progress : null,
          ),
        );
      }
    }

    if (source is StoreSource && storeSlice != null) {
      final accountLabels = {
        for (final acc in linkedStore?.accounts ?? const <StoreAccountInfo>[])
          acc.id: acc.displayName,
      };
      for (final entry in storeSlice.items) {
        if (_selectedAccount != null && entry.accountId != _selectedAccount) {
          continue;
        }
        if (entry.hidden && !_showHidden) continue;
        final storeLabel = linkedStore?.name ?? source.name;
        final accountSuffix =
            (linkedStore?.accounts.length ?? 0) > 1 &&
                entry.accountId != defaultStoreAccountId
            ? ' · ${accountLabels[entry.accountId] ?? entry.accountId}'
            : '';
        final activeJob =
            activeStoreJobs['${entry.storeId}:${entry.accountId}:${entry.productId}'];
        final subtitle = activeJob != null
            ? activeJob.shelfSubtitle(context.t)
            : entry.hidden
            ? '${context.t.hidden} · $storeLabel'
            : '$storeLabel$accountSuffix';
        if (!_matchesQuery(entry.title, subtitle, query)) continue;
        ImageProvider? image;
        if (isAdmin && online && server != null && entry.coverUrl != null) {
          final uri = Uri.tryParse(entry.coverUrl!);
          if (uri != null) {
            image = server.artwork.image(uri, cacheKey: entry.snapshot);
          }
        }
        items.add(
          _ShelfDisplayItem(
            entry: entry,
            subtitle: subtitle,
            image: image,
            isDownloading: activeJob != null,
            downloadProgress: activeJob == null
                ? null
                : activeJob.state == 'queued'
                ? 0
                : activeJob.importing
                ? null
                : activeJob.effectiveProgress,
            isCancelling: activeJob?.state == 'cancelling',
          ),
        );
      }
    }

    return items;
  }

  String _heading(BuildContext context, ShelfSource source) => switch (source) {
    AllGamesSource() => context.t.allGames,
    InstalledSource() => context.t.installed,
    ServerSource() => context.t.server,
    StoreSource(:final name) => name,
  };

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final source = _activeSource;
    final isPrivate = ref.watch(isPrivateVaultProvider);
    final localDb = isPrivate
        ? null
        : ref.watch(optionalLocalWorkspaceDatabaseProvider);
    _bindLocalDb(localDb);

    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final server = hasServer ? ref.watch(connectionProvider) : null;
    final online = server?.online == true;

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
    final grid = selectedPrefs.grid;

    final libraryAsync = hasServer ? ref.watch(libraryProvider) : null;
    final catalog = libraryAsync?.asData?.value;
    final storesState =
        hasServer &&
            isAdmin &&
            (source is StoreSource || ref.read(storesControllerProvider.exists))
        ? ref.watch(storesControllerProvider)
        : null;
    final linkedStore = source is StoreSource
        ? storesState?.stores
              .where((s) => s.id == source.storeId)
              .firstOrNull
        : null;
    final storeSlice = source is StoreSource
        ? storesState?.catalogFor(source.storeId)
        : null;
    final activeStoreJobs = <String, AdminJob>{};
    if (hasServer &&
        isAdmin &&
        online &&
        (source is AllGamesSource ||
            source is ServerSource ||
            source is StoreSource)) {
      final overview = ref.watch(adminOverviewProvider).asData?.value;
      if (overview != null) {
        for (final job in overview.jobs) {
          if (!job.isActive || job.store == null || job.productId == null) {
            continue;
          }
          final account = job.account ?? defaultStoreAccountId;
          activeStoreJobs.putIfAbsent(
            '${job.store}:$account:${job.productId}',
            () => job,
          );
        }
      }
    }
    final localTransfer = source is! StoreSource && hasServer && isDesktop
        ? ref.watch(
            transfersControllerProvider.select(
              (s) => (active: s.active, progress: s.progress),
            ),
          )
        : null;

    final items = _composeItems(
      source: source,
      serverNovels: catalog?.novels ?? const [],
      storesState: storesState,
      storeSlice: storeSlice,
      linkedStore: linkedStore,
      prefs: prefs,
      query: _search.text,
      server: server,
      isAdmin: isAdmin,
      grid: grid,
      activeStoreJobs: activeStoreJobs,
      localTransfer: localTransfer,
    );

    final showProgress =
        catalog?.refreshing == true ||
        storeSlice?.loading == true ||
        storeSlice?.syncing == true;
    final showStoreFilterBar =
        source is StoreSource &&
        storeSlice != null &&
        ((linkedStore?.accounts.length ?? 0) > 1 ||
            storeSlice.hiddenCount > 0 ||
            _showHidden);

    void changeLayout() => ref
        .read(settingsProvider.notifier)
        .update((current) => current.copyWith(grid: !current.grid));

    Widget openItem(_ShelfDisplayItem item) => switch (item.entry) {
      LocalShelfEntry() => DetailsView.local(game: item.localGame!),
      ServerShelfEntry() =>
        widget.detailsBuilder?.call(context, item.novel!) ??
            DetailsView(novel: item.novel!),
      StoreShelfEntry() => DetailsView.store(
        entry: item.entry as StoreShelfEntry,
        detailsBuilder: widget.detailsBuilder,
      ),
    };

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
          if (widget.sourceStrip != null) ...[
            widget.sourceStrip!,
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        _heading(context, source),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: colors.ink,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                            ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${items.length}',
                      style: TextStyle(color: colors.muted, fontSize: 15),
                    ),
                  ],
                ),
              ),
              if (source is InstalledSource && widget.onOpenSteam != null) ...[
                IconButton(
                  tooltip: t.openSteam,
                  onPressed: widget.onOpenSteam,
                  icon: Icon(
                    Icons.videogame_asset_rounded,
                    color: colors.muted,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              if (isDesktop && !isPrivate && localDb != null) ...[
                OutlinedButton.icon(
                  onPressed: () =>
                      AddGameDialog.show(context, database: localDb),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(t.addGame),
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: grid ? t.carousel : t.gridView,
                onPressed: changeLayout,
                icon: Icon(
                  grid ? Icons.view_carousel_rounded : Icons.grid_view_rounded,
                  color: colors.muted,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder(
            valueListenable: _search,
            builder: (context, value, field) => CallbackShortcuts(
              bindings: {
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
            child: TextField(
              focusNode: _searchFocus,
              controller: _search,
              onChanged: (_) => _filter(),
              onSubmitted: (_) => _results(),
              decoration: InputDecoration(
                hintText: t.search,
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: colors.muted,
                  size: 20,
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: t.cancel,
                        onPressed: _clear,
                        icon: Icon(
                          Icons.close_rounded,
                          color: colors.muted,
                          size: 18,
                        ),
                      ),
              ),
            ),
          ),
          if (showStoreFilterBar) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if ((linkedStore?.accounts.length ?? 0) > 1) ...[
                    FilterChip(
                      label: Text(t.allAccounts),
                      selected: _selectedAccount == null,
                      showCheckmark: false,
                      onSelected: (_) =>
                          setState(() => _selectedAccount = null),
                    ),
                    const SizedBox(width: 6),
                    for (final acc in linkedStore!.accounts) ...[
                      FilterChip(
                        label: Text(acc.displayName),
                        selected: _selectedAccount == acc.id,
                        showCheckmark: false,
                        onSelected: (_) =>
                            setState(() => _selectedAccount = acc.id),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                  if (storeSlice.hiddenCount > 0 || _showHidden)
                    FilterChip(
                      label: Text(t.showHidden),
                      selected: _showHidden,
                      showCheckmark: false,
                      onSelected: (selected) =>
                          setState(() => _showHidden = selected),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (online &&
              source is! StoreSource &&
              source is! InstalledSource &&
              widget.topBanner != null)
            widget.topBanner!(
              context,
              catalog?.novels ?? const [],
              _hostRevision,
            ),
          if (source is! StoreSource && catalog?.stale == true && hasServer)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                online ? t.refreshFailed : t.offlineLibrary,
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
            ),
          if (source is StoreSource && storeSlice?.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                t.storeSyncFailed,
                style: TextStyle(color: colors.statusError, fontSize: 13),
              ),
            ),
          SizedBox(
            height: 2,
            child: showProgress ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _pullRefresh,
              child: _buildShelfBody(
                context,
                source: source,
                items: items,
                grid: grid,
                hasServer: hasServer,
                libraryAsync: libraryAsync,
                catalog: catalog,
                storeSlice: storeSlice,
                openItem: openItem,
                online: online,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShelfBody(
    BuildContext context, {
    required ShelfSource source,
    required List<_ShelfDisplayItem> items,
    required bool grid,
    required bool hasServer,
    required AsyncValue<Catalog>? libraryAsync,
    required Catalog? catalog,
    required StoreCatalogSlice? storeSlice,
    required Widget Function(_ShelfDisplayItem item) openItem,
    required bool online,
  }) {
    final colors = AppColors.of(context);
    final t = context.t;

    if (source is! StoreSource &&
        hasServer &&
        libraryAsync?.hasError == true &&
        items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 80),
          Center(
            child: TextButton(
              autofocus: true,
              onPressed: () => ref.invalidate(libraryProvider),
              child: Text(t.retry),
            ),
          ),
        ],
      );
    }

    if (source is! StoreSource &&
        hasServer &&
        catalog == null &&
        items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (source is StoreSource &&
        (storeSlice == null || storeSlice.loading) &&
        items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (items.isEmpty) {
      final message = catalog?.refreshing == true || storeSlice?.syncing == true
          ? t.syncingLibrary
          : _search.text.isNotEmpty
          ? t.noMatches
          : source is StoreSource
          ? t.storeEmpty
          : source is InstalledSource
          ? t.nothingInstalled
          : t.emptyLibrary;
      return Focus(
        autofocus: true,
        skipTraversal: true,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                message,
                style: TextStyle(color: colors.muted, fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        Widget buildCard(BuildContext context, int i) {
          final item = items[i];
          return _ShelfCard(
            key: ValueKey(item.entry.key),
            item: item,
            focusNode: i == 0 ? _firstResult : null,
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => openItem(item)),
              );
              if (mounted && online && source is! StoreSource) {
                setState(() => _hostRevision++);
              }
            },
          );
        }

        if (grid) {
          const spacing = 16.0;
          const mainSpacing = 22.0;
          const maxExtent = 192.0;
          final availableWidth = box.maxWidth.clamp(120.0, 4096.0);
          final columns = (availableWidth / (maxExtent + spacing)).ceil().clamp(
            2,
            10,
          );
          final tileWidth =
              (availableWidth - spacing * (columns - 1)) / columns;
          final mainAxisExtent = tileWidth * 1.5 + 78.0;
          return GridView.builder(
            key: PageStorageKey('shelf-grid-${source.id}'),
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 10, bottom: 96),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: mainSpacing,
              mainAxisExtent: mainAxisExtent,
            ),
            itemCount: items.length,
            itemBuilder: buildCard,
          );
        }

        final height = box.maxHeight.clamp(220.0, 460.0);
        final cardWidth = ((height - 78.0) * (2 / 3)).clamp(120.0, 260.0);
        return Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: height,
            child: ListView.separated(
              key: PageStorageKey('shelf-carousel-${source.id}'),
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 10, bottom: 20),
              itemCount: items.length,
              itemBuilder: (context, i) => SizedBox(
                width: cardWidth,
                child: buildCard(context, i),
              ),
              separatorBuilder: (_, _) => const SizedBox(width: 16),
            ),
          ),
        );
      },
    );
  }
}

final class _ShelfDisplayItem {
  const _ShelfDisplayItem({
    required this.entry,
    required this.subtitle,
    this.image,
    this.novel,
    this.localGame,
    this.isDownloading = false,
    this.downloadProgress,
    this.isCancelling = false,
  });

  final ShelfEntry entry;
  final String subtitle;
  final ImageProvider? image;
  final Novel? novel;
  final LocalGame? localGame;
  final bool isDownloading;
  final double? downloadProgress;
  final bool isCancelling;
}

class _ShelfCard extends StatefulWidget {
  const _ShelfCard({
    super.key,
    required this.item,
    required this.focusNode,
    required this.onPressed,
  });

  final _ShelfDisplayItem item;
  final FocusNode? focusNode;
  final VoidCallback onPressed;

  @override
  State<_ShelfCard> createState() => _ShelfCardState();
}

class _ShelfCardState extends State<_ShelfCard> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final item = widget.item;
    final entry = item.entry;
    final dotColor = item.isDownloading
        ? (item.isCancelling ? colors.statusWarning : colors.ink)
        : entry.isInstalled
        ? colors.statusReady
        : colors.muted;

    return InkWell(
      focusNode: widget.focusNode,
      autofocus: widget.focusNode != null,
      borderRadius: BorderRadius.circular(10),
      onTap: widget.onPressed,
      onHover: (hovered) {
        if (mounted && _hovered != hovered) setState(() => _hovered = hovered);
      },
      onFocusChange: (focused) {
        if (mounted && _focused != focused) setState(() => _focused = focused);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: _focused
                  ? Border.all(color: colors.ink, width: 2)
                  : _hovered
                  ? Border.all(color: colors.ink.withValues(alpha: 0.35))
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  GameBoxCover(
                    title: entry.displayTitle,
                    seed: entry.key.hashCode,
                    image: item.image,
                    borderRadius: 10,
                  ),
                  if (item.isDownloading)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: item.downloadProgress,
                        minHeight: 3,
                        backgroundColor: colors.canvas.withValues(alpha: 0.65),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            entry.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.ink,
              fontSize: 13.5,
              height: 1.22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.15,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
