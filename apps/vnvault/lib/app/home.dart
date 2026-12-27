import 'package:adaptive_fold_kit/adaptive_fold_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../features/connections/connection_controller.dart';
import '../features/launcher/launcher_view.dart';
import '../features/launcher/resume_strip_view.dart';
import '../features/launcher/runtime.dart';
import '../features/launcher/steam_view.dart';
import '../features/library/details_view.dart';
import '../features/library/library_model.dart';
import '../features/library/library_view.dart';
import '../features/settings/settings_view.dart';
import '../features/work/work_controller.dart';
import '../features/work/work_view.dart';
import '../i18n/strings.g.dart';
import '../ui/art.dart';

enum _Section { library, installed, downloads, settings }

class Home extends ConsumerStatefulWidget {
  const Home({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;
  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> {
  _Section _section = _Section.library;

  Widget _buildDetails(BuildContext context, Novel novel) => DetailsView(
    novel: novel,
    actionsBuilder: (_, item) =>
        LauncherView(key: ValueKey(item.id), novel: item),
  );

  @override
  Widget build(BuildContext context) {
    final labels = context.t;
    final spec = AdaptiveLayoutSpec.of(context);
    final queueLength = isDesktop
        ? ref.watch(transfersControllerProvider.select((s) => s.queue.length))
        : 0;
    final current = ref.watch(connectionProvider);
    final runtime = ref.watch(gameRuntimeProvider);
    final tabs = [
      (_Section.library, Icons.local_library_rounded, labels.library),
      if (isDesktop)
        (_Section.installed, Icons.offline_pin_outlined, labels.installed),
      if (isDesktop)
        (_Section.downloads, Icons.downloading_rounded, labels.downloads),
      (_Section.settings, Icons.tune_rounded, labels.settings),
    ];
    final currentIndex = tabs.indexWhere((tab) => tab.$1 == _section);
    final activeIndex = currentIndex >= 0 ? currentIndex : 0;
    final activeSection = tabs[activeIndex].$1;
    final content = switch (activeSection) {
      _Section.library || _Section.installed => LibraryView(
        key: ValueKey(activeSection),
        installed: activeSection == _Section.installed,
        topBanner: (_, novels, revision) => ResumeStrip(
          key: ObjectKey(current),
          novels: novels,
          revision: revision,
        ),
        onOpenSteam: isDesktop && !runtime.private
            ? () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SteamLibrary(runtime: runtime),
                ),
              )
            : null,
        detailsBuilder: _buildDetails,
      ),
      _Section.downloads => const WorkView(),
      _Section.settings => SettingsView(onDisconnect: widget.onDisconnect),
    };
    final availableHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).vertical -
        MediaQuery.viewInsetsOf(context).vertical;
    final fullSidebar =
        spec.usesSidebar && availableHeight >= 218 + tabs.length * 54;
    final navigation = GlassContainer(
      tintColor: const Color(0xb7131d31),
      padding: const EdgeInsets.all(8),
      child: Flex(
        mainAxisSize: MainAxisSize.min,
        direction: spec.usesSidebar ? Axis.vertical : Axis.horizontal,
        children: [
          if (fullSidebar) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Icon(Icons.auto_stories_rounded, size: 34, color: accent),
            ),
            const Spacer(),
          ],
          for (final (section, icon, label) in tabs)
            Padding(
              padding: const EdgeInsets.all(2),
              child: IconButton(
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(50),
                  backgroundColor: section == activeSection ? accent : null,
                  foregroundColor: section == activeSection ? ink : mist,
                  focusColor: Colors.white38,
                ),
                tooltip: label,
                onPressed: () => setState(() => _section = section),
                icon: Badge(
                  isLabelVisible:
                      section == _Section.downloads && queueLength > 0,
                  label: Text('$queueLength'),
                  child: Icon(icon),
                ),
              ),
            ),
          if (fullSidebar) ...[
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Tooltip(
                message: current.online
                    ? context.t.connected
                    : context.t.offline,
                child: Icon(
                  current.online
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_rounded,
                  color: mist,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.gameButtonRight1): () =>
            setState(() => _section = tabs[(activeIndex + 1) % tabs.length].$1),
        const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
            setState(
              () => _section =
                  tabs[(activeIndex - 1 + tabs.length) % tabs.length].$1,
            ),
      },
      child: Scaffold(
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(.6, -1),
              radius: 1.35,
              colors: [Color(0xff233251), ink],
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(spec.usesSidebar ? 24 : 12),
              // Retain the same element and child positions when rotating.
              // Replacing Row with Column discards search, focus and scroll.
              // Keep shoulder shortcuts active even when the new tab has
              // no controls. Give each tab a fresh initial focus on entry.
              child: FocusScope(
                key: ValueKey(activeSection),
                autofocus: true,
                child: Flex(
                  direction: spec.usesSidebar ? Axis.horizontal : Axis.vertical,
                  verticalDirection: spec.usesSidebar
                      ? VerticalDirection.down
                      : VerticalDirection.up,
                  children: [
                    navigation,
                    const SizedBox(width: 26, height: 10),
                    Expanded(child: content),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
