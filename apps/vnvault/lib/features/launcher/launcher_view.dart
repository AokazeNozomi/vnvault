import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/saves.dart';

import '../../i18n/strings.g.dart';
import '../connections/connection_controller.dart';
import '../library/library_controller.dart';
import '../library/library_model.dart';
import '../settings/settings_controller.dart';
import '../work/work_controller.dart';
import '../work/work_repository.dart';
import 'launcher_controller.dart';
import 'runtime.dart';

class LauncherView extends ConsumerStatefulWidget {
  const LauncherView({required this.novel, super.key});
  final Novel novel;
  @override
  ConsumerState<LauncherView> createState() => _LauncherViewState();
}

class _LauncherViewState extends ConsumerState<LauncherView> {
  bool _busy = false;
  String? _status;
  Launcher get launcher => Launcher(
    ref.read(connectionProvider),
    widget.novel,
    ref.read(settingsProvider),
  );

  Future<void> _run(Future<void> Function(Launcher) action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action(launcher);
    } on SaveConflict {
      if (mounted) _status = context.t.conflict;
    } on Object {
      if (mounted) _status = context.t.error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _choose(String title, Map<String, String> options) async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final option in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(option.value),
              ),
            ),
          TextButton(
            onPressed: Navigator.of(context).pop,
            child: Text(context.t.cancel),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm(String title, String body) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.t.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(title),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _install(Launcher l, [String patch = '']) async {
    await ref
        .read(transfersControllerProvider.notifier)
        .enqueue(
          Download(
            entry: l.id,
            title: l.novel.title,
            patch: patch,
            paused: false,
          ),
        );
    if (mounted) _status = context.t.addedToDownloads;
  }

  Future<void> _patch(Launcher l) async {
    final options = await l.server.client.build.patches(l.id);
    if (!mounted) return;
    final patch = await _choose(context.t.patches, {
      '': context.t.originalBuild,
      for (final option in options) option: option,
    });
    if (patch != null && mounted) await _install(l, patch);
  }

  Future<void> _rollback(Launcher l) async {
    if (!await _confirm(context.t.rollback, context.t.rollbackPrompt)) {
      return;
    }
    await l.server.exclusive(l.id, () => l.server.installer.rollback(l.id));
    if (mounted) await ref.read(libraryProvider.notifier).refresh(local: true);
  }

  Future<void> _mapping(Launcher l) async {
    final current = await l.server.track(
      () => l.server.database.mapping(l.id, l.novel.folder),
    );
    if (!mounted) return;
    var path = current?.manifestPath ?? '';
    var title = current?.manifestTitle ?? '';
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t.saveLocations),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.t.manifestHelp),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: path,
                onChanged: (text) => path = text.trim(),
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(labelText: context.t.manifestPath),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: title,
                onChanged: (text) => title = text.trim(),
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(labelText: context.t.manifestTitle),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.t.cancel),
          ),
          if (current != null)
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.t.discoverSaves),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.t.useManifest),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await l.server.exclusive(l.id, () async {
      if (result) {
        await l.readRules(path, title, (await l.executable()).parent.path);
      }
      await l.server.database.setMapping(
        l.id,
        l.novel.folder,
        result ? path : '',
        result ? title : '',
      );
    });
    if (mounted) {
      _status = result ? context.t.rulesSaved : context.t.discoveryRestored;
    }
  }

  Future<void> _saves(Launcher l) async {
    final history = await l.server.exclusive(
      l.id,
      () async => (await l.saves()).history(),
    );
    if (!mounted) return;
    final selected = await _choose(context.t.saves, {
      'local': context.t.keepAndUpload,
      for (final item in history)
        item.id: context.t.saveDescription(
          heading: item.current
              ? context.t.currentSave
              : item.conflict
              ? context.t.conflictingSave
              : '',
          date: item.createdAt.toLocal(),
          files: item.files,
          bytes: item.bytes,
        ),
    });
    if (selected == null || !mounted) return;
    final upload = selected == 'local';
    if (!await _confirm(
      upload ? context.t.keepLocal : context.t.restoreSaves,
      upload ? context.t.uploadPrompt : context.t.restorePrompt,
    )) {
      return;
    }
    await l.server.exclusive(l.id, () async {
      final sync = await l.saves();
      if (upload) {
        await sync.keepLocal();
      } else {
        await sync.restore(selected);
      }
    });
    if (mounted) _status = context.t.savesSynced;
  }

  Future<void> _remote(Launcher l) async {
    final hosts = await l.hosts();
    if (!mounted) return;
    final options = <String, String>{};
    for (final host in hosts) {
      final id = label(host['id']);
      final name = label(host['name']);
      if (host['online'] != true || id.isEmpty) continue;
      if (host['entryId'] == l.id) {
        options['resume/$id'] = '${context.t.resume} · $name';
        options['stop/$id'] = '${context.t.stop} · $name';
      } else if (host['entryId'] == null) {
        options['start/$id'] = '${context.t.stream} · $name';
      }
    }
    if (options.isEmpty) {
      _status = context.t.noHosts;
      return;
    }
    final command = await _choose(context.t.stream, options);
    if (command == null || !mounted) return;
    final split = command.indexOf('/');
    final action = command.substring(0, split);
    final host = command.substring(split + 1);
    if (action == 'stop') {
      if (await _confirm(context.t.stop, context.t.stopPrompt)) {
        await l.control(host, action);
      }
      return;
    }
    final result = await l.control(host, action);
    final lease = label(result['lease']);
    if (lease.isEmpty) throw const FormatException();
    l.server.rememberLease(lease, l.id, host);
    try {
      if (!mounted ||
          l.server.closed ||
          (GameRuntime.supported && l.server.runtime.locked)) {
        return;
      }
      final endpoint = Uri.parse(label(result['endpoint']));
      if (endpoint.host.isEmpty ||
          endpoint.userInfo.isNotEmpty ||
          !(endpoint.scheme == 'wss' ||
              endpoint.scheme == 'ws' &&
                  {'localhost', '127.0.0.1', '::1'}.contains(endpoint.host))) {
        throw const FormatException();
      }
      final lost = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (context) => _Player(
            endpoint: endpoint,
            token: label(result['token']),
            webRtc: l.prefs.webRtc,
            software: l.prefs.software,
          ),
        ),
      );
      if (mounted && lost == true) {
        _status = context.t.streamLost;
      }
    } finally {
      await l.server.detach(lease);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final n = widget.novel;
    final online = ref.watch(connectionProvider).online;
    final downloads = ref.watch(transfersControllerProvider);
    final queued = downloads.queue.any((d) => d.entry == n.id);
    final desktop = GameRuntime.supported;
    final disabled = queued || _busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (desktop && n.installed)
              FilledButton.icon(
                autofocus: true,
                onPressed: disabled ? null : () => _run((l) => l.play()),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(t.play),
              ),
            if (desktop && online && !n.installed)
              FilledButton.icon(
                autofocus: true,
                onPressed: disabled ? null : () => _run(_install),
                icon: const Icon(Icons.download_rounded),
                label: Text(t.install),
              ),
            if (online)
              FilledButton.tonalIcon(
                autofocus: !desktop,
                onPressed: _busy ? null : () => _run(_remote),
                icon: const Icon(Icons.cast_rounded),
                label: Text(t.stream),
              ),
            if (desktop && n.installed && online)
              OutlinedButton(
                onPressed: disabled ? null : () => _run(_saves),
                child: Text(t.saves),
              ),
            if (desktop && n.installed)
              OutlinedButton(
                onPressed: disabled ? null : () => _run(_mapping),
                child: Text(context.t.saveLocations),
              ),
            if (desktop && online)
              OutlinedButton(
                onPressed: disabled ? null : () => _run(_patch),
                child: Text(t.patches),
              ),
            if (desktop && n.installed && online)
              OutlinedButton(
                onPressed: disabled ? null : () => _run(_install),
                child: Text(context.t.repair),
              ),
            if (desktop && n.installed)
              OutlinedButton(
                onPressed: disabled ? null : () => _run(_rollback),
                child: Text(context.t.rollback),
              ),
          ],
        ),
        if (queued || _busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(
              value: downloads.active == n.id ? downloads.progress : null,
            ),
          ),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_status!, semanticsLabel: _status),
          ),
      ],
    );
  }
}

class _Player extends StatelessWidget {
  const _Player({
    required this.endpoint,
    required this.token,
    required this.webRtc,
    required this.software,
  });
  final Uri endpoint;
  final String token;
  final bool webRtc, software;
  @override
  Widget build(BuildContext context) {
    void exit([bool lost = false]) {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(lost);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, shift: true): exit,
        const SingleActivator(LogicalKeyboardKey.gameButtonSelect): exit,
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            SelkiesPlayer(
              endpoint: endpoint,
              token: token,
              webRtc: webRtc,
              software: software,
              onDisconnected: (_) => exit(true),
            ),
            Align(
              alignment: Alignment.topLeft,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: IconButton.filledTonal(
                    tooltip: context.t.detach,
                    onPressed: exit,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
