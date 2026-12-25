import 'package:adaptive_fold_kit/adaptive_fold_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../core/art.dart';
import '../features/connections/connection_controller.dart';
import '../features/launcher/runtime.dart';
import '../features/library/library_view.dart';
import '../features/settings/settings_controller.dart';
import '../features/settings/settings_view.dart';
import '../features/work/work_controller.dart';
import '../features/work/work_view.dart';
import '../i18n/strings.g.dart';

class Home extends ConsumerStatefulWidget {
  const Home({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;
  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> {
  int _index = 0;
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(settingsProvider);
    final labels = context.t;
    final spec = AdaptiveLayoutSpec.of(context);
    final queue = ref.watch(transfersControllerProvider);
    final current = ref.watch(connectionProvider);
    final tabs = [
      (Icons.local_library_rounded, labels.library),
      if (GameRuntime.supported) (Icons.offline_pin_outlined, labels.installed),
      if (GameRuntime.supported) (Icons.downloading_rounded, labels.downloads),
      (Icons.tune_rounded, labels.settings),
    ];
    final content = switch (_index == tabs.length - 1 ? 3 : _index) {
      0 || 1 => LibraryView(key: ValueKey(_index), installed: _index == 1),
      2 => const WorkView(),
      _ => SettingsView(onDisconnect: widget.onDisconnect),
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
          for (final (index, (icon, label)) in tabs.indexed)
            Padding(
              padding: const EdgeInsets.all(2),
              child: IconButton(
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(50),
                  backgroundColor: index == _index ? accent : null,
                  foregroundColor: index == _index ? ink : mist,
                  focusColor: Colors.white38,
                ),
                tooltip: label,
                onPressed: () => setState(() => _index = index),
                icon: Badge(
                  isLabelVisible: index == 2 && queue.queue.isNotEmpty,
                  label: Text('${queue.queue.length}'),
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
            setState(() => _index = (_index + 1) % tabs.length),
        const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
            setState(() => _index = (_index - 1) % tabs.length),
      },
      child: InheritedGlassSurfaceStyle(
        surfaceStyle: prefs.solid
            ? GlassSurfaceStyle.solid
            : GlassSurfaceStyle.glass,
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
                  key: ValueKey(_index),
                  autofocus: true,
                  child: Flex(
                    direction: spec.usesSidebar
                        ? Axis.horizontal
                        : Axis.vertical,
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
      ),
    );
  }
}
