import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/glass_controls.dart';
import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';
import 'settings_controller.dart';

class SettingsView extends ConsumerWidget {
  const SettingsView({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;
  static const _revision = String.fromEnvironment('VNV_REVISION');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(settingsProvider);
    final update = ref.read(settingsProvider.notifier).update;
    final server = ref.read(connectionProvider);
    final segments = [
      GlassSegment(label: context.t.none),
      GlassSegment(label: context.t.mild),
      GlassSegment(label: context.t.all),
    ];
    Widget toggle(
      String title,
      bool value,
      void Function(bool value) onChanged, {
      bool autofocus = false,
    }) => FocusableGlassSwitchRow(
      title: Text(title),
      value: value,
      onChanged: onChanged,
      autofocus: autofocus,
    );
    Widget level(String title, int value, void Function(int value) onChanged) =>
        FocusableGlassSegmentedRow(
          title: Text(title),
          segments: segments,
          selectedIndex: value,
          onChanged: onChanged,
        );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(
                context.t.settings,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              if (RegExp(r'^[0-9a-f]{40}$').hasMatch(_revision))
                Tooltip(
                  message: _revision,
                  child: Text(
                    'VNVault · ${_revision.substring(0, 12)}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
            ],
          ),
        ),
        GlassGroupedSection(
          margin: const EdgeInsets.symmetric(vertical: 8),
          surfaceStyle: GlassSurfaceStyle.solid,
          children: [
            GlassListTile(
              title: Text(server.origin.host),
              subtitle: Text(
                server.online ? context.t.connected : context.t.offline,
              ),
              trailing: FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                height: 36,
                label: context.t.disconnect,
                onPressed: onDisconnect,
              ),
            ),
          ],
        ),
        GlassGroupedSection(
          margin: const EdgeInsets.only(top: 16, bottom: 8),
          surfaceStyle: GlassSurfaceStyle.solid,
          header: Text(context.t.library),
          children: [
            toggle(
              context.t.reduceTransparency,
              p.solid,
              (v) => update((current) => current.copyWith(solid: v)),
              autofocus: true,
            ),
            toggle(
              context.t.contentTags,
              p.content,
              (v) => update((current) => current.copyWith(content: v)),
            ),
            toggle(
              context.t.technicalTags,
              p.technical,
              (v) => update((current) => current.copyWith(technical: v)),
            ),
            toggle(
              context.t.sexualTags,
              p.sensitive,
              (v) => update((current) => current.copyWith(sensitive: v)),
            ),
            level(
              context.t.spoilers,
              p.spoiler,
              (v) => update((current) => current.copyWith(spoiler: v)),
            ),
            level(
              context.t.sexualImages,
              p.sexual,
              (v) => update((current) => current.copyWith(sexual: v)),
            ),
            level(
              context.t.violentImages,
              p.violence,
              (v) => update((current) => current.copyWith(violence: v)),
            ),
          ],
        ),
        GlassGroupedSection(
          margin: const EdgeInsets.only(top: 16, bottom: 8),
          surfaceStyle: GlassSurfaceStyle.solid,
          header: Text(context.t.remotePlay),
          children: [
            toggle(
              context.t.preferWebRtc,
              p.webRtc,
              (v) => update((current) => current.copyWith(webRtc: v)),
            ),
            toggle(
              context.t.highFrameRate,
              p.highFrameRate,
              (v) => update((current) => current.copyWith(highFrameRate: v)),
            ),
            if (!p.webRtc)
              toggle(
                context.t.softwareDecode,
                p.software,
                (v) => update((current) => current.copyWith(software: v)),
              ),
          ],
        ),
        if (Platform.isLinux || Platform.isWindows)
          GlassGroupedSection(
            margin: const EdgeInsets.only(top: 16, bottom: 8),
            surfaceStyle: GlassSurfaceStyle.solid,
            header: Text(context.t.localPlay),
            children: [
              toggle(
                context.t.syncAutomatically,
                p.sync,
                (v) => update((current) => current.copyWith(sync: v)),
              ),
              if (Platform.isLinux) ...[
                toggle(
                  context.t.useWine,
                  p.wine,
                  (v) => update((current) => current.copyWith(wine: v)),
                ),
                toggle(
                  context.t.japaneseLocale,
                  p.japanese,
                  (v) => update((current) => current.copyWith(japanese: v)),
                ),
                toggle(
                  'DXVK',
                  p.dxvk,
                  (v) => update((current) => current.copyWith(dxvk: v)),
                ),
                toggle(
                  'Gamescope',
                  p.gamescope,
                  (v) => update((current) => current.copyWith(gamescope: v)),
                ),
                if (!p.wine)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextFormField(
                      initialValue: p.protonPath,
                      decoration: InputDecoration(
                        labelText: context.t.protonPath,
                      ),
                      onChanged: (path) => update(
                        (current) => current.copyWith(protonPath: path.trim()),
                      ),
                    ),
                  ),
              ],
            ],
          ),
      ],
    );
  }
}
