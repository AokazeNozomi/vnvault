import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/saves.dart';

import '../../i18n/strings.g.dart';
import '../../ui/gamepad.dart';
import '../../ui/glass_controls.dart';
import '../connections/connection_controller.dart';
import '../library/library_controller.dart';
import '../library/library_model.dart';
import '../library/library_repository.dart';
import '../settings/settings_controller.dart';
import '../work/work_controller.dart';
import 'launcher_controller.dart';
import 'runtime.dart';
import 'save_locations_view.dart';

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

sealed class _SaveChoice {
  const _SaveChoice();
}

final class _KeepLocalSave extends _SaveChoice {
  const _KeepLocalSave();
}

final class _RestoreSave extends _SaveChoice {
  const _RestoreSave(this.snapshotId);
  final String snapshotId;
}

/// A read-only snapshot refreshed on entry, user refresh and player return.
/// Never persist session information in the library or a global provider.
class ResumeStrip extends ConsumerStatefulWidget {
  const ResumeStrip({super.key, required this.novels, required this.revision});
  final List<Novel> novels;
  final int revision;

  @override
  ConsumerState<ResumeStrip> createState() => _ResumeStripState();
}

class _ResumeStripState extends ConsumerState<ResumeStrip> {
  late Future<List<StreamHost>> _hosts;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _hosts = StreamHost.list(ref.read(connectionProvider));
  }

  @override
  void didUpdateWidget(ResumeStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) {
      _notice = null;
      _hosts = StreamHost.list(ref.read(connectionProvider));
    }
  }

  Future<void> _resume(Novel novel, StreamHost host) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final server = ref.read(connectionProvider);
    final database = ref.read(libraryDatabaseProvider);
    final launcher = Launcher(
      server,
      database,
      novel,
      ref.read(settingsProvider),
    );
    try {
      _notice = await _playRemote(context, launcher, host);
    } on Object {
      if (mounted) _notice = context.t.error;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _hosts = StreamHost.list(server);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(connectionProvider);
    return FutureBuilder<List<StreamHost>>(
      future: _hosts,
      builder: (context, snapshot) {
        if (!StreamHost.connected(server) ||
            snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        for (final host in snapshot.data ?? const <StreamHost>[]) {
          if (host.state != HostState.suspended) continue;
          final novel = widget.novels
              .where((n) => n.id == host.entry)
              .firstOrNull;
          if (novel == null) continue;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            novel.title,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            host.name,
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FocusableGlassButton(
                      style: GlassButtonStyle.prominent,
                      height: 40,
                      enabled: !_busy,
                      onPressed: _busy ? null : () => _resume(novel, host),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: context.t.resume,
                    ),
                  ],
                ),
                if (_notice != null) Text(_notice!),
              ],
            ),
          );
        }
        return _notice == null ? const SizedBox.shrink() : Text(_notice!);
      },
    );
  }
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
  Launcher get launcher => Launcher(
    ref.read(connectionProvider),
    ref.read(libraryDatabaseProvider),
    widget.novel,
    ref.read(settingsProvider),
  );

  Future<void> _run(Future<void> Function(Launcher) action) async {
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
      await action(launcher);
    } on SaveConflict {
      if (mounted) _status = context.t.conflict;
    } on SaveRecoveryRequired {
      if (mounted) _status = context.t.saveRecoveryRequired;
    } on SaveLocationError catch (error) {
      if (mounted) _status = error.message(context.t);
    } on Object {
      if (mounted) _status = context.t.error;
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

  Future<void> _install(Launcher l, [String patch = '']) async {
    await ref
        .read(transfersControllerProvider.notifier)
        .enqueue(entry: l.id, title: l.novel.title, patch: patch);
    if (mounted) _status = context.t.addedToDownloads;
  }

  Future<void> _patch(Launcher l) async {
    final options = await l.server.client.build.patches(l.id);
    if (!mounted) return;
    final patch = await _choose<String>(context.t.patches, [
      ('', context.t.originalBuild),
      for (final option in options) (option, option),
    ]);
    if (patch != null && mounted) await _install(l, patch);
  }

  Future<void> _rollback(Launcher l) async {
    if (!await _confirm(
      context,
      context.t.rollback,
      context.t.rollbackPrompt,
    )) {
      return;
    }
    await l.server.exclusive(
      l.id,
      () => l.server.installer.rollback(
        l.id,
        extraSaveFiles: (release, executable) => Launcher.extraSaveFiles(
          l.server,
          l.database,
          l.id,
          release,
          executable,
        ),
      ),
    );
    if (mounted) await ref.read(libraryProvider.notifier).refresh(local: true);
  }

  Future<void> _mapping(Launcher l) async {
    final saved = await l.savedLocations();
    if (!mounted) return;
    final review = await showDialog<SaveReview>(
      context: context,
      builder: (context) =>
          SaveLocationsDialog(launcher: l, current: saved.locations),
    );
    if (review == null || !mounted) return;
    await l.saveLocations(review);
    if (mounted) {
      _status = review.locations.automatic
          ? context.t.discoveryRestored
          : context.t.rulesSaved;
    }
  }

  Future<void> _saves(Launcher l) async {
    final history = await l.server.exclusive(
      l.id,
      () async => (await l.saves()).history(),
    );
    if (!mounted) return;
    final selected = await _choose<_SaveChoice>(context.t.saves, [
      (const _KeepLocalSave(), context.t.keepAndUpload),
      for (final item in history)
        (
          _RestoreSave(item.id),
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
    final upload = selected is _KeepLocalSave;
    if (!await _confirm(
      context,
      upload ? context.t.keepLocal : context.t.restoreSaves,
      upload ? context.t.uploadPrompt : context.t.restorePrompt,
    )) {
      return;
    }
    await l.server.exclusive(l.id, () async {
      final sync = await l.saves();
      switch (selected) {
        case _KeepLocalSave():
          await sync.keepLocal(reviewedHistory: history);
        case _RestoreSave(:final snapshotId):
          await sync.restore(snapshotId, reviewedHistory: history);
      }
    });
    if (mounted) _status = context.t.savesSynced;
  }

  Future<void> _remote(Launcher l) async {
    final hosts = await l.hosts();
    if (!mounted) return;
    final options = <(_HostChoice, String)>[];

    for (final host in hosts) {
      if (host.entry == l.id) {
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
        if (await _confirm(context, context.t.stop, context.t.stopPrompt) &&
            mounted &&
            StreamHost.connected(l.server)) {
          await l.control(
            host.id,
            StreamAction.stop,
            generation: host.generation,
          );
        }
      case _PlayHost(:final host):
        final status = await _playRemote(context, l, host);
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
          progress: s.active == n.id ? s.progress : null,
        ),
      ),
    );
    final queued = downloadState.queued;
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
              FocusableGlassButton(
                style: GlassButtonStyle.prominent,
                surfaceStyle: GlassSurfaceStyle.solid,
                autofocus: true,
                enabled: !disabled,
                onPressed: disabled ? null : () => _run((l) => l.play()),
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
            child: LinearProgressIndicator(value: downloadState.progress),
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

Future<bool> _confirm(BuildContext context, String title, String body) async {
  if (!context.mounted) return false;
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

/// Recheck before consuming a saved selection. The server can reassign a host
/// while the user is browsing, or while another client is connecting.
Future<String?> _playRemote(
  BuildContext context,
  Launcher l,
  StreamHost selected,
) async {
  var preparation = await l.prepareStream(selected);
  if (!context.mounted) {
    if (preparation is StreamReady) await l.server.detach(preparation.lease);
    return null;
  }
  if (preparation is StreamTakeoverRequired) {
    final confirmed = await _confirm(
      context,
      context.t.takeOver,
      context.t.takeOverPrompt(host: preparation.host.name),
    );
    if (!confirmed || !context.mounted) return null;
    preparation = await l.prepareStream(
      preparation.host,
      confirmedTakeover: true,
    );
    if (!context.mounted) {
      if (preparation is StreamReady) await l.server.detach(preparation.lease);
      return null;
    }
  }
  switch (preparation) {
    case StreamCancelled():
    case StreamTakeoverRequired():
      return null;
    case StreamChanged():
      return context.t.sessionChanged;
    case StreamReady(:final endpoint, :final token, :final lease):
      try {
        if (ModalRoute.of(context)?.isCurrent == false ||
            l.server.closed ||
            (GameRuntime.supported && l.server.runtime.locked)) {
          return null;
        }
        final lost = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            // The outgoing surface must clear as soon as playback stops.
            allowSnapshotting: false,
            builder: (context) => GamepadPlayback(
              child: _Player(
                endpoint: endpoint,
                token: token,
                webRtc: l.prefs.webRtc,
                software: l.prefs.software,
                frameRate: l.prefs.highFrameRate
                    ? SelkiesFrameRate.fps60
                    : SelkiesFrameRate.fps30,
              ),
            ),
          ),
        );
        return lost == true && context.mounted ? context.t.streamLost : null;
      } finally {
        await l.server.detach(lease);
      }
  }
}

class _Player extends StatelessWidget {
  const _Player({
    required this.endpoint,
    required this.token,
    required this.webRtc,
    required this.software,
    required this.frameRate,
  });
  final Uri endpoint;
  final String token;
  final bool webRtc, software;
  final SelkiesFrameRate frameRate;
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
        // Keep detach shortcuts live while the decoder opens. RemoteInput
        // can still autofocus when its first frame becomes available.
        body: FocusScope(
          autofocus: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SelkiesPlayer(
                reserveSelect: useNativeGamepad,
                endpoint: endpoint,
                auth: token.isEmpty
                    ? const SelkiesAnonymousAuth()
                    : SelkiesTokenAuth(token),
                webRtc: webRtc,
                software: software,
                frameRate: frameRate,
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
      ),
    );
  }
}
