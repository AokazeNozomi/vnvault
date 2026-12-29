import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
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
import '../../ui/console_chrome.dart';
import '../../ui/glass_controls.dart';
import '../connections/connection_controller.dart';
import '../downloads/downloads_controller.dart';
import '../settings/settings_controller.dart';
import '../stores/stores_controller.dart';
import 'add_game_dialog.dart';
import 'artwork_controls_view.dart';
import 'cover_picker_dialog.dart';
import 'library_controller.dart';
import 'library_model.dart';
import 'local_game_files.dart';
import 'title_edit_dialog.dart';
import 'vndb_match_dialog.dart';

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
  const DetailsView({required Novel this.novel, this.actionsBuilder, super.key})
    : localGame = null,
      storeEntry = null,
      detailsBuilder = null;

  const DetailsView.local({required LocalGame game, super.key})
    : novel = null,
      localGame = game,
      storeEntry = null,
      actionsBuilder = null,
      detailsBuilder = null;

  const DetailsView.store({
    required StoreShelfEntry entry,
    this.detailsBuilder,
    super.key,
  }) : novel = null,
       localGame = null,
       storeEntry = entry,
       actionsBuilder = null;

  final Novel? novel;
  final LocalGame? localGame;
  final StoreShelfEntry? storeEntry;
  final NovelActionsBuilder? actionsBuilder;
  final Widget Function(BuildContext context, Novel novel)? detailsBuilder;

  @override
  ConsumerState<DetailsView> createState() => _DetailsViewState();
}

class _DetailsViewState extends ConsumerState<DetailsView> {
  bool _failed = false;
  bool _actionBusy = false;
  bool _storeQueuedNotice = false;
  String? _actionStatus;
  late Novel? _selection = widget.novel;
  late LocalGame? _localGame = widget.localGame;
  late StoreShelfEntry? _storeEntry = widget.storeEntry;

  @override
  void initState() {
    super.initState();
    if (_selection != null) _load();
  }

  Future<void> _load() async {
    final target = _selection;
    if (target == null) return;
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

  Future<void> _runVndbMatch(Novel novel) async {
    final vndbId = await VndbMatchDialog.show(
      context,
      provider: 'metadata-vndb',
      title: context.t.vndbMatch,
      initialQuery: novel.title,
    );
    if (vndbId == null || !mounted) return;
    setState(() {
      _actionBusy = true;
      _actionStatus = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      await connection.track(
        () => connection.client.admin.execute(
          'match',
          jsonEncode({'id': novel.id, 'vndbId': vndbId}),
        ),
      );
      await ref.read(libraryProvider.notifier).refresh(metadataRefresh: true);
      if (mounted) setState(() => _actionStatus = context.t.matchSaved);
    } on Object {
      if (mounted) setState(() => _actionStatus = context.t.error);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _runChangeCover(Novel novel) async {
    final reviewedCover = novel.metadata['reviewedCover'];
    final reviewedHero = novel.metadata['reviewedHero'];
    final selectedGame = await VndbMatchDialog.show(
      context,
      provider: 'metadata-steamgriddb',
      title: context.t.changeCover,
      initialQuery: novel.title,
    );
    if (selectedGame == null || selectedGame.isEmpty || !mounted) return;
    final saved = await CoverPickerDialog.show(
      context,
      entryId: novel.id,
      game: selectedGame,
      coverVersion: reviewedCover is Fields && reviewedCover['version'] is String
          ? reviewedCover['version'] as String
          : null,
      heroVersion: reviewedHero is Fields && reviewedHero['version'] is String
          ? reviewedHero['version'] as String
          : null,
    );
    if (saved == true && mounted) {
      await ref.read(libraryProvider.notifier).refresh(metadataRefresh: true);
    }
  }

  Future<void> _runTitleEdit(Novel novel, TitleEditMode mode) async {
    final saved = await TitleEditDialog.show(
      context,
      entryId: novel.id,
      currentTitle: novel.title,
      initialMode: mode,
    );
    if (saved == true && mounted) {
      await ref.read(libraryProvider.notifier).refresh(metadataRefresh: true);
      setState(() => _actionStatus = context.t.titleOverrideSaved);
    }
  }

  @override
  Widget build(BuildContext context) => FocusScope(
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
    child: _selection != null
        ? _buildServerDetails(context, _selection!)
        : _localGame != null
        ? _buildLocalDetails(context, _localGame!)
        : _buildStoreDetails(context, _storeEntry!),
  );

  Widget _buildHeroScaffold({
    required BuildContext context,
    required Widget coverWidget,
    required Widget header,
    required List<Widget> sections,
    required bool autofocusBack,
    ImageProvider? heroImage,
  }) {
    final colors = AppColors.of(context);
    final t = context.t;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 340,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [colors.elevated, colors.canvas],
                    ),
                  ),
                ),
                if (heroImage != null)
                  Image(
                    image: heroImage,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        colors.canvas.withValues(alpha: 0.25),
                        colors.canvas.withValues(alpha: 0.72),
                        colors.canvas,
                      ],
                      stops: const [0, 0.58, 1],
                    ),
                  ),
                ),
              ],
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
                      vertical: 8,
                    ),
                    child: FocusableGlassButton(
                      autofocus: autofocusBack,
                      style: GlassButtonStyle.plain,
                      surfaceStyle: GlassSurfaceStyle.solid,
                      height: 38,
                      onPressed: Navigator.of(context).maybePop,
                      label: t.back,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 60),
                    children: [
                      LayoutBuilder(
                        builder: (context, box) => box.maxWidth < 600
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(width: 148, child: coverWidget),
                                  const SizedBox(height: 18),
                                  header,
                                ],
                              )
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(width: 196, child: coverWidget),
                                  const SizedBox(width: 28),
                                  Expanded(child: header),
                                ],
                              ),
                      ),
                      ...sections,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServerDetails(BuildContext context, Novel selected) {
    final t = context.t;
    final colors = AppColors.of(context);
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
    final isAdmin = ref.watch(isAdminProvider);
    final online = connection.online;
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
      proxyOrigin: connection.webOrigin,
      resolveRemote: (url) =>
          connection.artwork.image(url, cacheKey: novelCoverCacheKey(novel)),
    );
    final hero = resolveNovelHero(
      novel,
      prefs,
      online: online,
      proxyOrigin: connection.webOrigin,
      resolveRemote: (url) => connection.artwork.image(url),
    );

    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DetailsHeader(
          novel: novel,
          editions: editions,
          cover: cover,
          solid: prefs.solid,
          failed: _failed,
          actionsBuilder: widget.actionsBuilder,
          onSelectEdition: _selectEdition,
          onRetry: _load,
        ),
        if (isAdmin && online) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _actionBusy ? null : () => _runVndbMatch(novel),
                icon: const Icon(Icons.link_rounded, size: 17),
                label: Text(t.vndbMatch),
              ),
              OutlinedButton.icon(
                onPressed: _actionBusy ? null : () => _runChangeCover(novel),
                icon: const Icon(Icons.photo_library_outlined, size: 17),
                label: Text(t.changeCover),
              ),
              OutlinedButton.icon(
                onPressed: _actionBusy
                    ? null
                    : () => _runTitleEdit(novel, TitleEditMode.patches),
                icon: const Icon(Icons.layers_outlined, size: 17),
                label: Text(t.patches),
              ),
              OutlinedButton.icon(
                onPressed: _actionBusy
                    ? null
                    : () => _runTitleEdit(novel, TitleEditMode.title),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: Text(t.editTitle),
              ),
            ],
          ),
          if (_actionStatus != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _actionStatus!,
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
            ),
        ],
      ],
    );

    return _buildHeroScaffold(
      context: context,
      autofocusBack: !online && !novel.installed,
      heroImage: hero,
      coverWidget: GameBoxCover(
        title: novel.title,
        seed: 'server:${novel.id}'.hashCode,
        image: cover,
        borderRadius: 10,
      ),
      header: heading,
      sections: [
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
            resolveImage: (url) => connection.artwork.image(url),
          ),
        if (characters.isNotEmpty)
          _CharactersSection(
            characters: characters,
            prefs: prefs,
            online: online,
            resolveImage: (url) => connection.artwork.image(url),
          ),
        if (releases.isNotEmpty) _ReleasesSection(releases: releases),
        if (relations.isNotEmpty)
          _RelationsSection(
            relations: relations,
            actionsBuilder: widget.actionsBuilder,
          ),
        if (links.isNotEmpty) _LinksSection(links: links),
        if (meta.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 26),
            child: Text(novel.folder, style: TextStyle(color: colors.muted)),
          ),
      ],
    );
  }

  Widget _buildLocalDetails(BuildContext context, LocalGame game) {
    final colors = AppColors.of(context);
    final t = context.t;
    final localDb = ref.watch(isPrivateVaultProvider)
        ? null
        : ref.watch(optionalLocalWorkspaceDatabaseProvider);

    Future<void> play() async {
      setState(() {
        _actionBusy = true;
        _actionStatus = null;
      });
      try {
        await launchLocalGame(
          folderPath: game.folderPath,
          executablePath: game.executablePath,
        );
        final now = DateTime.now().toUtc();
        await localDb?.markPlayed(game.id, now);
        if (mounted) {
          setState(
            () => _localGame = LocalGame(
              id: game.id,
              title: game.title,
              folderPath: game.folderPath,
              executablePath: game.executablePath,
              coverPath: game.coverPath,
              steamAppId: game.steamAppId,
              addedAt: game.addedAt,
              lastPlayedAt: now,
            ),
          );
        }
      } on Object {
        if (mounted) setState(() => _actionStatus = t.executableMissing);
      } finally {
        if (mounted) setState(() => _actionBusy = false);
      }
    }

    Future<void> edit() async {
      if (localDb == null) return;
      final changed = await AddGameDialog.show(
        context,
        database: localDb,
        existing: game,
      );
      if (changed == true && mounted) {
        final rows = await localDb.allGames();
        final updated = rows.where((r) => r.id == game.id).firstOrNull;
        if (updated != null && mounted) {
          setState(() => _localGame = updated);
        }
      }
    }

    Future<void> remove() async {
      if (localDb == null) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t.removeGame),
          content: Text(t.removeGamePrompt(title: game.title)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(t.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(t.remove),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await localDb.removeGame(game.id);
      if (context.mounted) Navigator.of(context).pop();
    }

    final coverImage = localFileImage(game.coverPath);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.installed,
          style: TextStyle(
            color: colors.statusReady,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          game.title,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (isDesktop)
              FilledButton.icon(
                autofocus: true,
                onPressed: _actionBusy ? null : play,
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(t.play),
              ),
            if (isDesktop)
              OutlinedButton.icon(
                onPressed: _actionBusy
                    ? null
                    : () => unawaited(openLocalFolder(game.folderPath)),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(t.openFolder),
              ),
            if (localDb != null) ...[
              OutlinedButton.icon(
                onPressed: _actionBusy ? null : edit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(t.editGame),
              ),
              TextButton.icon(
                onPressed: _actionBusy ? null : remove,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: colors.statusError,
                ),
                label: Text(
                  t.remove,
                  style: TextStyle(color: colors.statusError),
                ),
              ),
            ],
          ],
        ),
        if (_actionStatus != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _actionStatus!,
              style: TextStyle(color: colors.statusError, fontSize: 13),
            ),
          ),
      ],
    );

    return _buildHeroScaffold(
      context: context,
      autofocusBack: !isDesktop,
      coverWidget: GameBoxCover(
        title: game.title,
        seed: 'local:${game.id}'.hashCode,
        image: coverImage,
        borderRadius: 10,
      ),
      header: header,
      sections: [
        _SectionCard(
          title: t.details,
          children: [
            ListTile(
              title: Text(t.gameFolder, style: TextStyle(color: colors.muted)),
              subtitle: SelectableText(
                game.folderPath,
                style: TextStyle(color: colors.ink),
              ),
            ),
            ListTile(
              title: Text(
                t.gameExecutable,
                style: TextStyle(color: colors.muted),
              ),
              subtitle: SelectableText(
                game.executablePath,
                style: TextStyle(color: colors.ink),
              ),
            ),
            if (game.steamAppId != null)
              ListTile(
                title: const Text('Steam App ID'),
                subtitle: Text('${game.steamAppId}'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildStoreDetails(BuildContext context, StoreShelfEntry entry) {
    final colors = AppColors.of(context);
    final t = context.t;
    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final connection = hasServer ? ref.watch(connectionProvider) : null;
    final online = connection?.online == true;
    if (hasServer && isAdmin && online) {
      ref.listen(adminOverviewProvider, (_, next) {
        if (!mounted || !_storeQueuedNotice) return;
        final hasActive =
            next.asData?.value.jobs.any(
              (job) =>
                  job.isActive &&
                  job.matchesStoreItem(
                    entry.storeId,
                    entry.accountId,
                    entry.productId,
                  ),
            ) ??
            false;
        if (hasActive) {
          setState(() => _storeQueuedNotice = false);
        }
      });
    }
    final activeJob = hasServer && isAdmin && online
        ? ref
              .watch(adminOverviewProvider)
              .asData
              ?.value
              .jobs
              .where(
                (job) =>
                    job.isActive &&
                    job.matchesStoreItem(
                      entry.storeId,
                      entry.accountId,
                      entry.productId,
                    ),
              )
              .firstOrNull
        : null;
    final showLiveBar =
        activeJob != null &&
        (activeJob.state == 'running' ||
            activeJob.state == 'cancelling' ||
            activeJob.importing);
    final activeDetails = activeJob == null || activeJob.importing
        ? ''
        : activeJob.progressDetails(t);
    final matchedNovel =
        activeJob == null && hasServer && ref.read(libraryProvider.exists)
        ? ref
              .watch(libraryProvider)
              .asData
              ?.value
              .novels
              .where((novel) {
                final rawStoreCover = novel.metadata['storeCover'];
                if (rawStoreCover is! Fields) return false;
                final store = rawStoreCover['store'];
                final productId = rawStoreCover['productId'];
                if (store != entry.storeId || productId != entry.productId) {
                  return false;
                }
                final rawAccount = rawStoreCover['account'];
                final account = rawAccount is String && rawAccount.isNotEmpty
                    ? rawAccount
                    : defaultStoreAccountId;
                return account == entry.accountId;
              })
              .firstOrNull
        : null;
    ImageProvider? cover;
    if (isAdmin && online && connection != null && entry.coverUrl != null) {
      final uri = Uri.tryParse(entry.coverUrl!);
      if (uri != null) {
        cover = connection.artwork.image(
          uri,
          cacheKey: entry.snapshot.isNotEmpty ? entry.snapshot : activeJob?.id,
        );
      }
    }

    void openMatchedNovel(Novel target) {
      if (widget.detailsBuilder case final buildServer?) {
        unawaited(
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(builder: (ctx) => buildServer(ctx, target)),
          ),
        );
        return;
      }
      setState(() {
        _selection = target;
        _storeEntry = null;
        _failed = false;
        _actionStatus = null;
        _storeQueuedNotice = false;
      });
      unawaited(_load());
    }

    Future<void> queueToServer() async {
      setState(() {
        _actionBusy = true;
        _storeQueuedNotice = false;
        _actionStatus = null;
      });
      try {
        await ref
            .read(storesControllerProvider.notifier)
            .queueDownloads(
              storeId: entry.storeId,
              accountId: entry.accountId,
              productIds: [entry.productId],
              snapshot: entry.snapshot,
              titles: {entry.productId: entry.title},
            );
        if (mounted) {
          setState(() => _storeQueuedNotice = true);
          ref.invalidate(adminOverviewProvider);
        }
      } on Object {
        if (mounted) setState(() => _actionStatus = t.error);
      } finally {
        if (mounted) setState(() => _actionBusy = false);
      }
    }

    Future<void> cancelDownload() async {
      final job = activeJob;
      if (job == null) return;
      final approved = await confirmAction(
        context,
        title: t.cancelDownload,
        message: '${entry.title}\n\n${t.cancelDownloadWarning}',
        destructive: true,
      );
      if (!approved || !mounted) return;
      setState(() {
        _actionBusy = true;
        _actionStatus = null;
      });
      try {
        await ref
            .read(downloadsControllerProvider.notifier)
            .changeJob(job.id, cancel: true);
      } on Object {
        if (mounted) setState(() => _actionStatus = t.error);
      } finally {
        if (mounted) setState(() => _actionBusy = false);
      }
    }

    Future<void> toggleHidden() async {
      setState(() {
        _actionBusy = true;
        _storeQueuedNotice = false;
        _actionStatus = null;
      });
      try {
        final controller = ref.read(storesControllerProvider.notifier);
        if (entry.hidden) {
          await controller.unhideStoreItem(
            storeId: entry.storeId,
            accountId: entry.accountId,
            productId: entry.productId,
          );
        } else {
          await controller.hideStoreItem(
            storeId: entry.storeId,
            accountId: entry.accountId,
            productId: entry.productId,
          );
        }
        if (mounted) {
          setState(
            () => _storeEntry = StoreShelfEntry(
              storeId: entry.storeId,
              accountId: entry.accountId,
              productId: entry.productId,
              title: entry.title,
              coverUrl: entry.coverUrl,
              owned: entry.owned,
              installed: entry.installed,
              hidden: !entry.hidden,
              snapshot: entry.snapshot,
              metadata: entry.metadata,
            ),
          );
        }
      } on Object {
        if (mounted) setState(() => _actionStatus = t.error);
      } finally {
        if (mounted) setState(() => _actionBusy = false);
      }
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.hidden ? t.hidden : entry.storeId,
          style: TextStyle(
            color: colors.muted,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          entry.title,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(height: 16),
        if (isAdmin && connection?.online == true)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (matchedNovel != null && entry.snapshot.isEmpty)
                FilledButton.icon(
                  autofocus: true,
                  onPressed: () => openMatchedNovel(matchedNovel),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(t.details),
                )
              else ...[
                FilledButton.icon(
                  autofocus: true,
                  onPressed:
                      _actionBusy || activeJob != null || entry.snapshot.isEmpty
                      ? null
                      : queueToServer,
                  icon: Icon(
                    activeJob != null
                        ? Icons.downloading_rounded
                        : Icons.cloud_download_outlined,
                    size: 18,
                  ),
                  label: Text(
                    activeJob == null
                        ? t.downloadToServer
                        : activeJob.importing
                        ? t.downloadPhaseImporting
                        : activeJob.state == 'queued'
                        ? t.downloadPhaseQueued
                        : activeJob.state == 'cancelling'
                        ? t.downloadPhaseCancelling
                        : t.downloadingToServer,
                  ),
                ),
                if (matchedNovel != null)
                  OutlinedButton.icon(
                    onPressed: () => openMatchedNovel(matchedNovel),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: Text(t.details),
                  ),
              ],
              if (activeJob != null && activeJob.canCancel)
                OutlinedButton.icon(
                  onPressed: _actionBusy ? null : cancelDownload,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(t.cancelDownload),
                ),
              OutlinedButton.icon(
                onPressed: _actionBusy ? null : toggleHidden,
                icon: Icon(
                  entry.hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                label: Text(entry.hidden ? t.unhideItem : t.hideItem),
              ),
            ],
          ),
        if (activeJob != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showLiveBar) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: activeJob.importing
                            ? null
                            : activeJob.effectiveProgress,
                        minHeight: 5,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    [
                      activeJob.localizedPhase(t),
                      if (activeDetails.isNotEmpty) activeDetails,
                    ].join(' · '),
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        if (_storeQueuedNotice && activeJob == null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              t.storeQueued,
              style: TextStyle(color: colors.muted, fontSize: 13),
            ),
          ),
        if (_actionStatus != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _actionStatus!,
              style: TextStyle(color: colors.muted, fontSize: 13),
            ),
          ),
      ],
    );

    return _buildHeroScaffold(
      context: context,
      autofocusBack: !isAdmin,
      heroImage: cover,
      coverWidget: GameBoxCover(
        title: entry.title,
        seed: entry.key.hashCode,
        image: cover,
        borderRadius: 10,
      ),
      header: header,
      sections: [
        _SectionCard(
          title: t.details,
          children: [
            ListTile(
              title: Text(t.stores, style: TextStyle(color: colors.muted)),
              subtitle: Text(
                entry.storeId,
                style: TextStyle(color: colors.ink),
              ),
            ),
            ListTile(
              title: const Text('Product ID'),
              subtitle: SelectableText(
                entry.productId,
                style: TextStyle(color: colors.ink),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: colors.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.hairline),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: colors.hairline),
                    Material(
                      type: MaterialType.transparency,
                      child: children[i],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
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
    final colors = AppColors.of(context);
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
            style: TextStyle(color: colors.muted, fontWeight: FontWeight.w600),
          ),
        Text(
          novel.title,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
          ),
        ),
        if (original.isNotEmpty && original != novel.title.trim())
          Text(original, style: TextStyle(color: colors.muted, fontSize: 18)),
        if (romaji.isNotEmpty &&
            romaji != novel.title.trim() &&
            romaji != original)
          Text(romaji, style: TextStyle(color: colors.muted)),
        if (alternateTitles.isNotEmpty)
          Text(alternateTitles, style: TextStyle(color: colors.muted)),
        if (novel.publishers.isNotEmpty)
          Text(
            '${t.publishers} · ${novel.publishers}',
            style: TextStyle(color: colors.muted),
          ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 18,
          runSpacing: 8,
          children: [
            if (label(meta['released']).isNotEmpty)
              Text(
                label(meta['released']),
                style: TextStyle(color: colors.muted),
              ),
            if (meta['rating'] case final num score)
              Text('★  $score / 100', style: TextStyle(color: colors.ink)),
            if (meta['length'] case final num length)
              Text(
                t.durationMinutes(length: length),
                style: TextStyle(color: colors.muted),
              ),
            if (novel.installed)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.statusReady,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    t.downloaded,
                    style: TextStyle(color: colors.statusReady),
                  ),
                ],
              ),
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
          style: const TextStyle(fontSize: 15.5, height: 1.55),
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
          runSpacing: 6,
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
                    borderRadius: 16,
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
                    borderRadius: BorderRadius.circular(10),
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
        for (final c in characters)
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
