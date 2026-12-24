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
            items: const [
              DropdownMenuItem(value: 0, child: Text('None')),
              DropdownMenuItem(value: 1, child: Text('Mild')),
              DropdownMenuItem(value: 2, child: Text('All')),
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
          subtitle: Text(server.online ? 'Connected' : 'Offline'),
          trailing: TextButton(
            onPressed: onDisconnect,
            child: Text(context.t.disconnect),
          ),
        ),
        heading('Library'),
        toggle(
          'Reduce transparency',
          p.solid,
          (v) => save(p.copyWith(solid: v)),
        ),
        toggle(
          'Show technical tags',
          p.technical,
          (v) => save(p.copyWith(technical: v)),
        ),
        toggle(
          'Show sexual tags',
          p.sensitive,
          (v) => save(p.copyWith(sensitive: v)),
        ),
        level('Spoilers', p.spoiler, (v) => save(p.copyWith(spoiler: v))),
        level('Sexual imagery', p.sexual, (v) => save(p.copyWith(sexual: v))),
        level(
          'Violent imagery',
          p.violence,
          (v) => save(p.copyWith(violence: v)),
        ),
        heading('Remote play'),
        toggle(
          'Use WebRTC instead of WebSockets',
          p.webRtc,
          (v) => save(p.copyWith(webRtc: v)),
        ),
        if (!p.webRtc)
          toggle(
            'Use software decoding',
            p.software,
            (v) => save(p.copyWith(software: v)),
          ),
        if (Platform.isLinux || Platform.isWindows) ...[
          heading('Local play'),
          toggle(
            'Synchronize saves on launch and exit',
            p.sync,
            (v) => save(p.copyWith(sync: v)),
          ),
        ],
        if (Platform.isLinux) ...[
          toggle(
            'Use Wine instead of UMU',
            p.wine,
            (v) => save(p.copyWith(wine: v)),
          ),
          toggle(
            'Japanese locale',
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
              decoration: const InputDecoration(labelText: 'Proton directory'),
              onChanged: (path) => save(p.copyWith(protonPath: path.trim())),
            ),
        ],
      ],
    );
  }
}
