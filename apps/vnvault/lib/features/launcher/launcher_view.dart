import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../i18n/strings.g.dart';
import '../../ui/glass_controls.dart';
import '../connections/connection_controller.dart';
import '../downloads/downloads_model.dart';
import '../library/library_model.dart';
import '../work/work_controller.dart';
import 'launcher_controller.dart';
import 'save_locations_view.dart';
import 'stream_controller.dart';
import 'stream_player_view.dart';

sealed class _HostChoice {
  const _HostChoice();
}

final class _PlayHost extends _HostChoice {
  const _PlayHost(this.host);
  final StreamHost host;
}

final class _StopHost extends _HostChoice {
  const _StopHost(this.host);
  final StreamHost host;
}

class LauncherView extends ConsumerStatefulWidget {
  const LauncherView({required this.novel, super.key});
  final Novel novel;
  @override
  ConsumerState<LauncherView> createState() => _LauncherViewState();
}

class _LauncherViewState extends ConsumerState<LauncherView> {
  bool _busy = false;
  String? _status;

  LauncherController get _launcher =>
      ref.read(launcherControllerProvider.notifier);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final previous = FocusManager.instance.primaryFocus;
    final restore =
        previous?.context?.findAncestorWidgetOfExactType<LauncherView>() ==
        widget;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) _status = describeLauncherError(error, context.t);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Disabling the controls clears focus. Restore the invoking button
        // after it re-enables, without interrupting subsequent navigation.
        if (restore) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                previous?.context != null &&
                ModalRoute.isCurrentOf(context) == true &&
                FocusScope.of(context).focusedChild == null) {
              previous!.requestFocus();
            }
          });
        }
      }
    }
  }

  Future<T?> _choose<T>(String title, List<(T value, String label)> options) {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) {
      return Future.value();
    }
    return showDialog<T>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final (index, option) in options.indexed)
            InkWell(
              autofocus: index == 0,
              onTap: () => Navigator.pop(context, option.$1),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 16,
                  horizontal: 24,
                ),
                child: Text(option.$2),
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

  Future<void> _install([String patch = '']) async {
    final novel = widget.novel;
    await ref
        .read(transfersControllerProvider.notifier)
        .enqueue(entry: novel.id, title: novel.title, patch: patch);
    if (mounted) _status = context.t.addedToDownloads;
  }

  Future<void> _patch() async {
    final options = await _launcher.patches(widget.novel.id);
    if (!mounted) return;
    final patch = await _choose<String>(context.t.patches, [
      ('', context.t.originalBuild),
      for (final option in options) (option, option),
    ]);
    if (patch != null && mounted) await _install(patch);
  }

  Future<void> _rollback() async {
    if (!await confirmLauncherAction(
      context,
      context.t.rollback,
      context.t.rollbackPrompt,
    )) {
      return;
    }
    await _launcher.rollback(widget.novel);
  }

  Future<void> _mapping() async {
    final novel = widget.novel;
    final launcher = _launcher;
    final saved = await launcher.savedLocations(novel);
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final review = await showDialog<SaveReview>(
      context: context,
      builder: (context) => SaveLocationsDialog(
        supportsRegistry: launcher.supportsRegistry,
        onReview: (input) => launcher.reviewLocations(novel, input),
        current: saved.locations,
      ),
    );
    if (review == null || !mounted) return;
    await launcher.saveLocations(novel, review);
    if (mounted) {
      _status = review.locations.automatic
          ? context.t.discoveryRestored
          : context.t.rulesSaved;
    }
  }

  Future<void> _saves() async {
    final novel = widget.novel;
    final launcher = _launcher;
    final history = await launcher.saveHistory(novel);
    if (!mounted) return;
    final selected = await _choose<SaveChoice>(context.t.saves, [
      (const KeepLocalSave(), context.t.keepAndUpload),
      for (final item in history)
        (
          RestoreSave(item.id),
          context.t.saveDescription(
            heading: item.current
                ? context.t.currentSave
                : item.conflict
                ? context.t.conflictingSave
                : '',
            date: item.createdAt.toLocal(),
            files: context.t.saveFileCount(n: item.files),
            bytes: context.t.saveByteCount(n: item.bytes),
          ),
        ),
    ]);
    if (selected == null || !mounted) return;
    final upload = selected is KeepLocalSave;
    if (!await confirmLauncherAction(
      context,
      upload ? context.t.keepLocal : context.t.restoreSaves,
      upload ? context.t.uploadPrompt : context.t.restorePrompt,
    )) {
      return;
    }
    await launcher.applySaveChoice(novel, selected, history);
    if (mounted) _status = context.t.savesSynced;
  }

  Future<void> _remote() async {
    final stream = ref.read(remoteStreamProvider.notifier);
    final hosts = await stream.hosts();
    if (!mounted) return;
    final options = <(_HostChoice, String)>[];

    for (final host in hosts) {
      if (host.entry == widget.novel.id) {
        final status = switch (host.state) {
          HostState.running => context.t.sessionRunning,
          HostState.waiting => context.t.sessionWaiting,
          HostState.suspended => context.t.sessionSuspended,
          HostState.idle => throw StateError('Idle host has a game'),
        };
        final action = host.needsTakeover
            ? context.t.takeOver
            : context.t.resume;
        options.add((_PlayHost(host), '$action · ${host.name} · $status'));
        options.add((_StopHost(host), '${context.t.stop} · ${host.name}'));
      } else if (host.state == HostState.idle) {
        options.add((_PlayHost(host), '${context.t.stream} · ${host.name}'));
      }
    }
    if (options.isEmpty) {
      _status = context.t.noHosts;
      return;
    }
    final choice = await _choose<_HostChoice>(context.t.stream, options);
    if (choice == null || !mounted) return;
    switch (choice) {
      case _StopHost(:final host):
        if (await confirmLauncherAction(
              context,
              context.t.stop,
              context.t.stopPrompt,
            ) &&
            mounted &&
            stream.connected) {
          await stream.control(
            widget.novel.id,
            host.id,
            StreamAction.stop,
            generation: host.generation,
          );
        }
      case _PlayHost(:final host):
        final status = await playRemoteStream(
          context,
          stream,
          widget.novel.id,
          host,
        );
        if (mounted) _status = status;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final n = widget.novel;
    final online = ref.watch(connectionProvider).online;
    final downloadState = ref.watch(
      transfersControllerProvider.select(
        (s) => (
          queued: s.queue.any((d) => d.entry == n.id),
          active: s.active == n.id,
          progress: s.active == n.id ? s.progress : null,
          downloaded: s.active == n.id ? s.downloadedBytes : null,
          total: s.active == n.id ? s.totalBytes : null,
        ),
      ),
    );
    final downloadDetails = downloadState.active
        ? formatTransferProgress(
            progress: downloadState.progress,
            downloadedBytes: downloadState.downloaded,
            totalBytes: downloadState.total,
            strings: t,
          )
        : '';
    final queued = downloadState.queued;
    final desktop = isDesktop;
    final disabled = queued || _busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (desktop && n.installed)
              FocusableGlassButton(
                style: GlassButtonStyle.prominent,
                surfaceStyle: GlassSurfaceStyle.solid,
                autofocus: true,
                enabled: !disabled,
                onPressed: disabled
                    ? null
                    : () => _run(() => _launcher.play(n)),
                icon: const Icon(Icons.play_arrow_rounded),
                label: t.play,
              ),
            if (desktop && online && !n.installed)
              FocusableGlassButton(
                style: GlassButtonStyle.prominent,
                surfaceStyle: GlassSurfaceStyle.solid,
                autofocus: true,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_install),
                icon: const Icon(Icons.download_rounded),
                label: t.install,
              ),
            if (online)
              FocusableGlassButton(
                style: GlassButtonStyle.filled,
                surfaceStyle: GlassSurfaceStyle.solid,
                autofocus: !desktop || queued,
                enabled: !_busy,
                onPressed: _busy ? null : () => _run(_remote),
                icon: const Icon(Icons.cast_rounded),
                label: t.stream,
              ),
            if (desktop && n.installed && online)
              FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_saves),
                label: t.saves,
              ),
            if (desktop && n.installed)
              FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_mapping),
                label: context.t.saveLocations,
              ),
            if (desktop && online)
              FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_patch),
                label: t.patches,
              ),
            if (desktop && n.installed && online)
              FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_install),
                label: context.t.repair,
              ),
            if (desktop && n.installed)
              FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run(_rollback),
                label: context.t.rollback,
              ),
          ],
        ),
        if (queued || _busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(value: downloadState.progress),
                if (downloadDetails.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    downloadDetails,
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ],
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
