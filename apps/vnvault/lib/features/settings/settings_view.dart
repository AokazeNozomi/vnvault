import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
    Widget heading(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
      child: Text(label, style: Theme.of(context).textTheme.titleLarge),
    );
    Widget toggle(
      String title,
      bool value,
      void Function(bool value) update, {
      bool autofocus = false,
    }) => SwitchListTile(
      title: Text(title),
      value: value,
      onChanged: update,
      autofocus: autofocus,
    );
    Widget level(String title, int value, void Function(int value) update) =>
        ListTile(
          title: Text(title),
          trailing: DropdownButton<int>(
            value: value,
            onChanged: (level) => update(level!),
            items: [
              DropdownMenuItem(value: 0, child: Text(context.t.none)),
              DropdownMenuItem(value: 1, child: Text(context.t.mild)),
              DropdownMenuItem(value: 2, child: Text(context.t.all)),
            ],
          ),
        );
    return ListView(
      children: [
        Wrap(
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
        ListTile(
          title: Text(server.origin.host),
          subtitle: Text(
            server.online ? context.t.connected : context.t.offline,
          ),
          trailing: TextButton(
            onPressed: onDisconnect,
            child: Text(context.t.disconnect),
          ),
        ),
        heading(context.t.library),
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
        heading(context.t.remotePlay),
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
        if (Platform.isLinux || Platform.isWindows) ...[
          heading(context.t.localPlay),
          toggle(
            context.t.syncAutomatically,
            p.sync,
            (v) => update((current) => current.copyWith(sync: v)),
          ),
        ],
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
            TextFormField(
              initialValue: p.protonPath,
              decoration: InputDecoration(labelText: context.t.protonPath),
              onChanged: (path) => update(
                (current) => current.copyWith(protonPath: path.trim()),
              ),
            ),
        ],
      ],
    );
  }
}
