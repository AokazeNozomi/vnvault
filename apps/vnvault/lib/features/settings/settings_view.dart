import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';
import 'settings_controller.dart';

class SettingsView extends ConsumerWidget {
  const SettingsView({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(settingsProvider);
    final save = ref.read(settingsProvider.notifier).set;
    final server = ref.read(connectionProvider);
    Widget heading(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
      child: Text(label, style: Theme.of(context).textTheme.titleLarge),
    );
    Widget toggle(String title, bool value, void Function(bool value) update) =>
        SwitchListTile(title: Text(title), value: value, onChanged: update);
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
        Text(
          context.t.settings,
          style: Theme.of(context).textTheme.headlineMedium,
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
          (v) => save(p.copyWith(solid: v)),
        ),
        toggle(
          context.t.technicalTags,
          p.technical,
          (v) => save(p.copyWith(technical: v)),
        ),
        toggle(
          context.t.sexualTags,
          p.sensitive,
          (v) => save(p.copyWith(sensitive: v)),
        ),
        level(
          context.t.spoilers,
          p.spoiler,
          (v) => save(p.copyWith(spoiler: v)),
        ),
        level(
          context.t.sexualImages,
          p.sexual,
          (v) => save(p.copyWith(sexual: v)),
        ),
        level(
          context.t.violentImages,
          p.violence,
          (v) => save(p.copyWith(violence: v)),
        ),
        heading(context.t.remotePlay),
        toggle(
          context.t.preferWebRtc,
          p.webRtc,
          (v) => save(p.copyWith(webRtc: v)),
        ),
        if (!p.webRtc)
          toggle(
            context.t.softwareDecode,
            p.software,
            (v) => save(p.copyWith(software: v)),
          ),
        if (Platform.isLinux || Platform.isWindows) ...[
          heading(context.t.localPlay),
          toggle(
            context.t.syncAutomatically,
            p.sync,
            (v) => save(p.copyWith(sync: v)),
          ),
        ],
        if (Platform.isLinux) ...[
          toggle(context.t.useWine, p.wine, (v) => save(p.copyWith(wine: v))),
          toggle(
            context.t.japaneseLocale,
            p.japanese,
            (v) => save(p.copyWith(japanese: v)),
          ),
          toggle('DXVK', p.dxvk, (v) => save(p.copyWith(dxvk: v))),
          toggle(
            'Gamescope',
            p.gamescope,
            (v) => save(p.copyWith(gamescope: v)),
          ),
          if (!p.wine)
            TextFormField(
              initialValue: p.protonPath,
              decoration: InputDecoration(labelText: context.t.protonPath),
              onChanged: (path) => save(p.copyWith(protonPath: path.trim())),
            ),
        ],
      ],
    );
  }
}
