import 'dart:async';

import 'package:adaptive_fold_kit/adaptive_fold_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/session_providers.dart';
import '../core/theme.dart';
import '../features/auth/connect_server_dialog.dart';
import '../features/connections/connection_controller.dart';
import '../features/downloads/downloads_controller.dart';
import '../features/downloads/downloads_view.dart';
import '../features/launcher/launcher_view.dart';
import '../features/launcher/resume_strip_view.dart';
import '../features/launcher/runtime.dart';
import '../features/launcher/steam_view.dart';
import '../features/library/details_view.dart';
import '../features/library/library_model.dart';
import '../features/library/library_view.dart';
import '../features/settings/settings_controller.dart';
import '../features/settings/settings_view.dart';
import '../features/stores/stores_controller.dart';
import '../features/stores/stores_model.dart';
import '../i18n/strings.g.dart';

sealed class _ShellDestination {
  const _ShellDestination();

  String get id;
}

final class _LibraryDestination extends _ShellDestination {
  const _LibraryDestination(this.source);
  final ShelfSource source;

  @override
  String get id => 'lib:${source.id}';
}

final class _DownloadsDestination extends _ShellDestination {
  const _DownloadsDestination();

  @override
  String get id => 'downloads';
}

final class _SettingsDestination extends _ShellDestination {
  const _SettingsDestination();

  @override
  String get id => 'settings';
}

enum _CompactTab { library, downloads, settings }

/// Unified VNVault shell replacing `Home`.
/// - Wide: fixed ~228px neutral left rail (`LIBRARY`, `STORES`, `Downloads`,
///   `Settings`, bottom pinned `Server` card).
/// - Compact: horizontal source strip + floating bottom 3-tab pill (`Library`,
///   `Downloads`, `Settings`) using colorless Liquid Glass on native iOS
///   inside the app's single `AppBackdropScope`.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    required this.onDisconnect,
    this.onConnectServer,
    super.key,
  });

  final Future<void> Function() onDisconnect;
  final VoidCallback? onConnectServer;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  _ShellDestination _destination = const _LibraryDestination(AllGamesSource());
  ShelfSource _lastLibrarySource = const AllGamesSource();
  int _scrollToTopRevision = 0;
  final Map<String, GlobalKey> _contentKeys = {};

  GlobalKey _keyFor(String id) =>
      _contentKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'shell:$id'));

  Widget _buildDetails(BuildContext context, Novel novel) => DetailsView(
    novel: novel,
    actionsBuilder: (_, item) =>
        LauncherView(key: ValueKey(item.id), novel: item),
  );

  void _selectSource(ShelfSource source) {
    final alreadySelected =
        _destination is _LibraryDestination &&
        (_destination as _LibraryDestination).source == source;
    if (alreadySelected && source is StoreSource) {
      setState(() => _scrollToTopRevision++);
      unawaited(
        ref
            .read(storesControllerProvider.notifier)
            .refresh(source.storeId, sync: true),
      );
      return;
    }
    setState(() {
      _lastLibrarySource = source;
      _destination = _LibraryDestination(source);
    });
  }

  void _selectCompactTab(_CompactTab tab) {
    setState(() {
      _destination = switch (tab) {
        _CompactTab.library => _LibraryDestination(_lastLibrarySource),
        _CompactTab.downloads => const _DownloadsDestination(),
        _CompactTab.settings => const _SettingsDestination(),
      };
    });
  }

  List<_ShellDestination> _cycleTargets({
    required bool hasServer,
    required List<LinkedStore> stores,
  }) => [
    const _LibraryDestination(AllGamesSource()),
    if (isDesktop) const _LibraryDestination(InstalledSource()),
    if (hasServer) const _LibraryDestination(ServerSource()),
    for (final store in stores)
      _LibraryDestination(StoreSource(storeId: store.id, name: store.name)),
    const _DownloadsDestination(),
    const _SettingsDestination(),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final spec = AdaptiveLayoutSpec.of(context);
    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final isPrivate = ref.watch(isPrivateVaultProvider);
    final solid = ref.watch(settingsProvider.select((p) => p.solid));
    final connection = hasServer ? ref.watch(connectionProvider) : null;
    final runtime = ref.watch(gameRuntimeProvider);
    final auth = ref.watch(optionalAuthControllerProvider);

    final storesState = hasServer && isAdmin && connection?.online == true
        ? ref.watch(storesControllerProvider)
        : const StoresState();
    final linkedStores = storesState.stores;

    final queueLength = hasServer
        ? ref.watch(downloadCountsProvider).totalBadge
        : 0;

    final targets = _cycleTargets(
      hasServer: hasServer,
      stores: linkedStores,
    );
    var active = _destination;
    if (active is _LibraryDestination) {
      final source = active.source;
      final invalidServer = source is ServerSource && !hasServer;
      final invalidInstalled = source is InstalledSource && !isDesktop;
      final invalidStore =
          source is StoreSource &&
          (!hasServer ||
              !isAdmin ||
              !linkedStores.any((s) => s.id == source.storeId));
      if (invalidServer || invalidInstalled || invalidStore) {
        active = const _LibraryDestination(AllGamesSource());
      }
    }

    final activeCompactTab = switch (active) {
      _LibraryDestination() => _CompactTab.library,
      _DownloadsDestination() => _CompactTab.downloads,
      _SettingsDestination() => _CompactTab.settings,
    };

    final openConnect =
        widget.onConnectServer ??
        ref.watch(openConnectDialogProvider) ??
        (auth == null
            ? null
            : () => ConnectServerDialog.show(context, auth: auth));

    final compactSourceStrip = !spec.usesSidebar && active is _LibraryDestination
        ? _CompactSourceStrip(
            active: active.source,
            hasServer: hasServer,
            stores: linkedStores,
            onSelect: _selectSource,
          )
        : null;

    final content = KeyedSubtree(
      key: _keyFor(active.id),
      child: switch (active) {
        _LibraryDestination(:final source) => LibraryView(
          key: ValueKey('library-source-${source.id}'),
          source: source,
          installed: source is InstalledSource,
          sourceStrip: compactSourceStrip,
          scrollToTopRevision: _scrollToTopRevision,
          topBanner: connection == null
              ? null
              : (_, novels, revision) => ResumeStrip(
                  key: ObjectKey(connection),
                  novels: novels,
                  revision: revision,
                ),
          onOpenSteam: isDesktop && !runtime.private && !isPrivate
              ? () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SteamLibrary(runtime: runtime),
                  ),
                )
              : null,
          detailsBuilder: _buildDetails,
        ),
        _DownloadsDestination() => const DownloadsView(),
        _SettingsDestination() => SettingsView(
          onDisconnect: widget.onDisconnect,
        ),
      },
    );

    final activeIndex = targets.indexWhere((item) => item.id == active.id);
    final resolvedIndex = activeIndex >= 0 ? activeIndex : 0;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.gameButtonRight1): () =>
            setState(() {
              final next = targets[(resolvedIndex + 1) % targets.length];
              _destination = next;
              if (next is _LibraryDestination) _lastLibrarySource = next.source;
            }),
        const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
            setState(() {
              final next =
                  targets[(resolvedIndex - 1 + targets.length) %
                      targets.length];
              _destination = next;
              if (next is _LibraryDestination) _lastLibrarySource = next.source;
            }),
      },
      child: Scaffold(
        backgroundColor: colors.canvas,
        body: FocusScope(
          key: ValueKey(active.id),
          autofocus: true,
          child: spec.usesSidebar
              ? Row(
                  children: [
                    _Sidebar(
                      active: active,
                      hasServer: hasServer,
                      isAdmin: isAdmin,
                      connection: connection,
                      userLabel: auth?.state.capabilities?.userDisplayLabel,
                      stores: linkedStores,
                      queueLength: queueLength,
                      onSelectSource: _selectSource,
                      onSelectDownloads: () => setState(
                        () => _destination = const _DownloadsDestination(),
                      ),
                      onSelectSettings: () => setState(
                        () => _destination = const _SettingsDestination(),
                      ),
                      onConnectServer: openConnect,
                      onDisconnect: widget.onDisconnect,
                    ),
                    Expanded(
                      child: SafeArea(
                        left: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(28, 22, 28, 0),
                          child: content,
                        ),
                      ),
                    ),
                  ],
                )
              : Stack(
                  children: [
                    SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: content,
                      ),
                    ),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: MediaQuery.paddingOf(context).bottom + 12,
                      child: Center(
                        child: _FloatingBottomPill(
                          active: activeCompactTab,
                          queueLength: queueLength,
                          solid: solid,
                          onSelect: _selectCompactTab,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.active,
    required this.hasServer,
    required this.isAdmin,
    required this.connection,
    required this.userLabel,
    required this.stores,
    required this.queueLength,
    required this.onSelectSource,
    required this.onSelectDownloads,
    required this.onSelectSettings,
    required this.onConnectServer,
    required this.onDisconnect,
  });

  final _ShellDestination active;
  final bool hasServer;
  final bool isAdmin;
  final LibraryConnection? connection;
  final String? userLabel;
  final List<LinkedStore> stores;
  final int queueLength;
  final ValueChanged<ShelfSource> onSelectSource;
  final VoidCallback onSelectDownloads;
  final VoidCallback onSelectSettings;
  final VoidCallback? onConnectServer;
  final Future<void> Function() onDisconnect;

  bool _isSourceSelected(ShelfSource source) =>
      active is _LibraryDestination &&
      (active as _LibraryDestination).source == source;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    return Container(
      width: 228,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(right: BorderSide(color: colors.hairline)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.auto_stories_rounded,
                      size: 20,
                      color: colors.ink,
                    ),
                    const SizedBox(width: 9),
                    Text(
                      'VNVault',
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SectionLabel(t.library.toUpperCase()),
                      const SizedBox(height: 4),
                      _SidebarRow(
                        icon: Icons.grid_view_rounded,
                        label: t.allGames,
                        selected: _isSourceSelected(const AllGamesSource()),
                        onTap: () => onSelectSource(const AllGamesSource()),
                      ),
                      if (isDesktop)
                        _SidebarRow(
                          icon: Icons.check_circle_outline_rounded,
                          label: t.installed,
                          selected: _isSourceSelected(const InstalledSource()),
                          onTap: () => onSelectSource(const InstalledSource()),
                        ),
                      if (hasServer)
                        _SidebarRow(
                          icon: Icons.dns_outlined,
                          label: t.server,
                          selected: _isSourceSelected(const ServerSource()),
                          onTap: () => onSelectSource(const ServerSource()),
                        ),
                      if (hasServer && isAdmin && stores.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _SectionLabel(t.stores.toUpperCase()),
                        const SizedBox(height: 4),
                        for (final store in stores)
                          _SidebarRow(
                            icon: Icons.storefront_outlined,
                            label: store.name,
                            selected: _isSourceSelected(
                              StoreSource(storeId: store.id, name: store.name),
                            ),
                            onTap: () => onSelectSource(
                              StoreSource(storeId: store.id, name: store.name),
                            ),
                          ),
                      ],
                      const SizedBox(height: 14),
                      Divider(color: colors.hairline, height: 1),
                      const SizedBox(height: 14),
                      _SidebarRow(
                        icon: Icons.downloading_rounded,
                        label: t.downloads,
                        selected: active is _DownloadsDestination,
                        badgeCount: queueLength,
                        onTap: onSelectDownloads,
                      ),
                      _SidebarRow(
                        icon: Icons.tune_rounded,
                        label: t.settings,
                        selected: active is _SettingsDestination,
                        onTap: onSelectSettings,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _ServerCard(
                connection: connection,
                isAdmin: isAdmin,
                userLabel: userLabel,
                onConnectServer: onConnectServer,
                onOpenSettings: onSelectSettings,
                onDisconnect: onDisconnect,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    child: Text(
      text,
      style: TextStyle(
        color: AppColors.of(context).muted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.9,
      ),
    ),
  );
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected ? colors.elevated : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? colors.ink : colors.muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? colors.ink : colors.muted,
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: colors.hairline,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({
    required this.connection,
    required this.isAdmin,
    required this.userLabel,
    required this.onConnectServer,
    required this.onOpenSettings,
    required this.onDisconnect,
  });

  final LibraryConnection? connection;
  final bool isAdmin;
  final String? userLabel;
  final VoidCallback? onConnectServer;
  final VoidCallback onOpenSettings;
  final Future<void> Function() onDisconnect;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final server = connection;

    if (server == null) {
      return Material(
        color: colors.elevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: colors.hairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onConnectServer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.add_link_rounded, size: 18, color: colors.ink),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    t.connectServer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final statusText = userLabel != null && userLabel!.isNotEmpty
        ? userLabel!
        : isAdmin
        ? t.admin
        : server.online
        ? t.connected
        : t.offline;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.hairline),
      ),
      child: PopupMenuButton<String>(
        tooltip: t.server,
        onSelected: (value) {
          if (value == 'settings') {
            onOpenSettings();
          } else if (value == 'disconnect') {
            unawaited(onDisconnect());
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(value: 'settings', child: Text(t.settings)),
          PopupMenuItem(value: 'disconnect', child: Text(t.disconnect)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: server.online ? colors.statusReady : colors.muted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      server.origin.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      statusText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(Icons.unfold_more_rounded, size: 16, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactSourceStrip extends StatelessWidget {
  const _CompactSourceStrip({
    required this.active,
    required this.hasServer,
    required this.stores,
    required this.onSelect,
  });

  final ShelfSource active;
  final bool hasServer;
  final List<LinkedStore> stores;
  final ValueChanged<ShelfSource> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final sources = <(ShelfSource, String)>[
      (const AllGamesSource(), t.allGames),
      if (isDesktop) (const InstalledSource(), t.installed),
      if (hasServer) (const ServerSource(), t.server),
      for (final store in stores)
        (StoreSource(storeId: store.id, name: store.name), store.name),
    ];
    if (sources.length <= 1) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (source, label) in sources) ...[
            ChoiceChip(
              label: Text(label),
              selected: active == source,
              showCheckmark: false,
              onSelected: (_) => onSelect(source),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

class _FloatingBottomPill extends StatelessWidget {
  const _FloatingBottomPill({
    required this.active,
    required this.queueLength,
    required this.solid,
    required this.onSelect,
  });

  final _CompactTab active;
  final int queueLength;
  final bool solid;
  final ValueChanged<_CompactTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final useIosGlass =
        Theme.of(context).platform == TargetPlatform.iOS && !isWeb && !solid;

    final row = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PillTabButton(
            icon: Icons.grid_view_rounded,
            label: t.library,
            selected: active == _CompactTab.library,
            onTap: () => onSelect(_CompactTab.library),
          ),
          const SizedBox(width: 2),
          _PillTabButton(
            icon: Icons.downloading_rounded,
            label: t.downloads,
            selected: active == _CompactTab.downloads,
            badgeCount: queueLength,
            onTap: () => onSelect(_CompactTab.downloads),
          ),
          const SizedBox(width: 2),
          _PillTabButton(
            icon: Icons.tune_rounded,
            label: t.settings,
            selected: active == _CompactTab.settings,
            onTap: () => onSelect(_CompactTab.settings),
          ),
        ],
      ),
    );

    if (useIosGlass) {
      return GlassContainer(
        surfaceStyle: GlassSurfaceStyle.glass,
        shape: const LiquidRoundedSuperellipse(borderRadius: 999),
        tintColor: colors.surface.withValues(alpha: 0.62),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: row,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: row,
      ),
    );
  }
}

class _PillTabButton extends StatelessWidget {
  const _PillTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Tooltip(
      message: label,
      child: Material(
        color: selected ? colors.elevated : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Badge(
                  isLabelVisible: badgeCount > 0,
                  label: Text('$badgeCount'),
                  child: Icon(
                    icon,
                    size: 17,
                    color: selected ? colors.ink : colors.muted,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? colors.ink : colors.muted,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
