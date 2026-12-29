import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/platform.dart';
import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../../ui/console_chrome.dart';
import '../auth/connect_server_dialog.dart';
import '../work/work_controller.dart';
import 'downloads_controller.dart';
import 'downloads_model.dart';
import 'promote_dialog.dart';

/// Unified Downloads view combining:
/// 1. This Device (desktop server-to-PC transfers via [WorkController])
/// 2. Server Store Downloads (admin queue with cancel/retry)
/// 3. Needs Attention (admin persisted inbox with install/patch/verify/delete)
class DownloadsView extends ConsumerStatefulWidget {
  const DownloadsView({super.key});

  @override
  ConsumerState<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends ConsumerState<DownloadsView> {
  int _inboxPage = 1;

  Future<void> _refresh() async {
    final hasServer = ref.read(hasServerConnectionProvider);
    final isAdmin = ref.read(isAdminProvider);
    if (hasServer && isDesktop) {
      unawaited(ref.read(transfersControllerProvider.notifier).reconcile());
    }
    if (hasServer && isAdmin) {
      ref.read(downloadsControllerProvider.notifier).refreshAll();
    }
  }

  Future<void> _scanLibrary() async {
    final result = await ref
        .read(downloadsControllerProvider.notifier)
        .scanLibrary();
    if (!mounted) return;
    notifyMessage(
      context,
      context.t.libraryScanned(count: result.count ?? 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final s = context.t;
    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final auth = ref.watch(optionalAuthControllerProvider);
    final openConnect =
        ref.watch(openConnectDialogProvider) ??
        (auth == null
            ? null
            : () => ConnectServerDialog.show(context, auth: auth));

    final showDeviceSection =
        !hasServer ||
        (!ref.watch(isWebPlatformProvider) &&
            isDesktop &&
            Theme.of(context).platform != TargetPlatform.iOS);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                s.downloads,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: colors.ink,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              if (hasServer && isAdmin)
                ConsoleActionButton(
                  s.scanLibrary,
                  Icons.manage_search_rounded,
                  _scanLibrary,
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                if (showDeviceSection)
                  _ThisDeviceSection(
                    hasServer: hasServer,
                    onConnect: openConnect,
                  ),
                if (hasServer && isAdmin) ...[
                  const _ServerDownloadsSection(),
                  _NeedsAttentionSection(
                    page: _inboxPage,
                    onPageChanged: (next) => setState(() => _inboxPage = next),
                  ),
                ],
                if (!showDeviceSection && !isAdmin)
                  ConsoleSectionCard(
                    title: s.downloadsUnavailableTitle,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: colors.muted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              s.downloadsUnavailableBody,
                              style: TextStyle(
                                color: colors.muted,
                                fontSize: 13.5,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ThisDeviceSection extends ConsumerWidget {
  const _ThisDeviceSection({
    required this.hasServer,
    required this.onConnect,
  });

  final bool hasServer;
  final VoidCallback? onConnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final s = context.t;

    if (!hasServer) {
      return ConsoleSectionCard(
        title: s.thisDevice,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.connectForDownloads,
                  style: TextStyle(color: colors.muted, fontSize: 13.5),
                ),
                if (onConnect != null) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: onConnect,
                    child: Text(s.connectServer),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    final state = ref.watch(transfersControllerProvider);
    final transfers = ref.read(transfersControllerProvider.notifier);

    return ConsoleSectionCard(
      title: s.thisDevice,
      children: [
        if (state.queue.isEmpty)
          Text(
            s.noDownloads,
            style: TextStyle(color: colors.muted, fontSize: 13),
          ),
        for (final task in state.queue)
          ConsoleRow(
            title: task.title,
            icon: task.entry == state.active
                ? Icons.downloading_rounded
                : task.paused
                ? Icons.pause_circle_outline_rounded
                : Icons.schedule_rounded,
            iconColor: task.paused ? colors.statusWarning : colors.ink,
            subtitle: [
              task.patch.isEmpty ? s.baseGame : task.patch,
              if (task.entry != state.active)
                task.paused && task.saveRecovery
                    ? s.saveRecoveryRequired
                    : task.paused
                    ? s.pausedAfterError
                    : s.queued,
            ].join(' · '),
            footer: task.entry == state.active
                ? const _ActiveTransferBar()
                : null,
            actions: [
              if (task.paused)
                IconButton(
                  tooltip: s.retry,
                  icon: const Icon(Icons.replay, size: 18),
                  onPressed: () => transfers.enqueue(
                    entry: task.entry,
                    title: task.title,
                    patch: task.patch,
                  ),
                ),
              IconButton(
                tooltip: s.cancel,
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => transfers.cancel(task.entry),
              ),
            ],
          ),
      ],
    );
  }
}

class _ActiveTransferBar extends ConsumerWidget {
  const _ActiveTransferBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final transfer = ref.watch(
      transfersControllerProvider.select(
        (s) => (
          progress: s.progress,
          downloaded: s.downloadedBytes,
          total: s.totalBytes,
        ),
      ),
    );
    final details = formatTransferProgress(
      progress: transfer.progress,
      downloadedBytes: transfer.downloaded,
      totalBytes: transfer.total,
      strings: context.t,
    );
    return _ProgressFooter(
      value: transfer.progress,
      label: details,
      color: colors.muted,
    );
  }
}

class _ProgressFooter extends StatelessWidget {
  const _ProgressFooter({
    required this.value,
    required this.label,
    required this.color,
  });

  final double? value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: value, minHeight: 4),
        ),
        if (label.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(label, style: TextStyle(color: color, fontSize: 11.5)),
        ],
      ],
    );
  }
}

class _ServerDownloadsSection extends ConsumerWidget {
  const _ServerDownloadsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final s = context.t;
    return ConsoleSectionCard(
      title: s.serverStoreDownloads,
      children: [
        ConsoleFetch(
          value: ref.watch(adminOverviewProvider),
          onRetry: () => ref.invalidate(adminOverviewProvider),
          builder: (overview) {
            final jobs = overview.jobs;
            if (jobs.isEmpty) {
              return Text(
                s.noServerDownloads,
                style: TextStyle(color: colors.muted, fontSize: 13),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final job in jobs)
                  _ServerJobRow(job, key: ValueKey(job.identity)),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ServerJobRow extends ConsumerWidget {
  const _ServerJobRow(this.job, {super.key});
  final AdminJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final s = context.t;
    final submitted = localTime(job.submittedAt);
    final finished = localTime(job.finishedAt);

    Future<Future<void> Function()?> prepareChange({
      required bool cancel,
    }) async {
      final approved = await confirmAction(
        context,
        title: cancel ? s.cancelDownload : s.retryDownload,
        message:
            '${job.label}\n\n${cancel ? s.cancelDownloadWarning : s.retryDownloadWarning}',
        destructive: cancel,
      );
      if (!approved) return null;
      return () => ref
          .read(downloadsControllerProvider.notifier)
          .changeJob(job.id, cancel: cancel);
    }

    final (icon, color) = job.importing
        ? (Icons.inventory_2_outlined, colors.ink)
        : switch (job.state) {
            'complete' => (Icons.check_circle_outline, colors.statusReady),
            'cancelled' => (Icons.cancel_outlined, colors.muted),
            'failed' => (Icons.error_outline, colors.statusError),
            'running' => (Icons.downloading_rounded, colors.ink),
            'cancelling' => (Icons.downloading_rounded, colors.statusWarning),
            _ => (Icons.pending_actions_outlined, colors.muted),
          };
    final showLiveBar =
        job.state == 'running' || job.state == 'cancelling' || job.importing;
    final progressDetails = showLiveBar && !job.importing
        ? job.progressDetails(s)
        : '';

    return ConsoleRow(
      title: job.title ?? job.label,
      icon: icon,
      iconColor: color,
      badges: [
        StatusBadge(
          job.isActive ? job.localizedPhase(s) : job.state,
          color: color,
        ),
      ],
      subtitle: [
        if (job.title != null) job.label,
        if (job.state == 'failed') ?localizedDownloadFailure(job.reason, s),
        if (submitted.isNotEmpty) submitted,
        if (!job.importing && finished.isNotEmpty) finished,
        if (job.bytes != null) sizeLabel(job.bytes, unknown: s.unknownSize),
        if (job.sha256 != null) s.sha256Prefix(hash: job.sha256!),
      ].join(' · '),
      footer: showLiveBar
          ? _ProgressFooter(
              value: job.importing ? null : job.effectiveProgress,
              label: progressDetails,
              color: colors.muted,
            )
          : null,
      actions: [
        if (job.canCancel)
          ConsoleActionButton.prepared(
            s.cancelDownload,
            Icons.stop_circle_outlined,
            () => prepareChange(cancel: true),
            destructive: true,
          ),
        if (job.canRetry)
          ConsoleActionButton.prepared(
            s.retryDownload,
            Icons.refresh,
            () => prepareChange(cancel: false),
          ),
      ],
    );
  }
}

class _NeedsAttentionSection extends ConsumerWidget {
  const _NeedsAttentionSection({
    required this.page,
    required this.onPageChanged,
  });

  final int page;
  final ValueChanged<int> onPageChanged;

  Future<void> _verify(BuildContext context, WidgetRef ref, StagedFile file) async {
    final s = context.t;
    final ok = await ref
        .read(downloadsControllerProvider.notifier)
        .checkStaged(file, remove: false);
    if (!context.mounted) return;
    notifyMessage(
      context,
      ok ? s.checksumVerified : s.checksumDamaged,
      error: !ok,
    );
  }

  Future<Future<void> Function()?> _prepareRemove(
    BuildContext context,
    WidgetRef ref,
    StagedFile file,
  ) async {
    final s = context.t;
    final size = sizeLabel(file.bytes, unknown: s.unknownSize);
    final approved = await confirmAction(
      context,
      title: s.removeStagedTitle,
      message: '${s.removeStagedWarning(size: size)}\n\nSHA-256\n${file.sha256}',
      destructive: true,
    );
    if (!approved) return null;
    return () async {
      final ok = await ref
          .read(downloadsControllerProvider.notifier)
          .checkStaged(file, remove: true);
      if (!context.mounted) return;
      if (!ok) throw AdminMessageException(s.stagedDeletionFailed);
      if (page > 1) onPageChanged(1);
      notifyMessage(context, s.stagedRemoved);
    };
  }

  Future<Future<void> Function()?> _preparePromote(
    BuildContext context,
    WidgetRef ref,
    StagedFile file, {
    required bool patch,
  }) async {
    final request = await showPromoteDialog(context, file, patch: patch);
    if (request == null) return null;
    return () async {
      await ref
          .read(downloadsControllerProvider.notifier)
          .promoteStaged(request);
      if (!context.mounted) return;
      notifyMessage(context, context.t.stagedPromoted);
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final s = context.t;
    final provider = adminInboxProvider(page);
    return ConsoleSectionCard(
      title: s.needsAttention,
      children: [
        ConsoleFetch(
          value: ref.watch(provider),
          onRetry: () => ref.invalidate(provider),
          builder: (result) {
            if (!result.configured) {
              return Text(
                s.inboxUnavailable,
                style: TextStyle(color: colors.muted, fontSize: 13),
              );
            }
            final entries = result.items;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.inboxSummary(
                    count: result.count,
                    size: sizeLabel(
                      result.stagedBytes,
                      unknown: s.unknownSize,
                    ),
                    free: sizeLabel(result.freeBytes, unknown: s.unknownSize),
                  ),
                  style: TextStyle(color: colors.muted, fontSize: 12.5),
                ),
                const SizedBox(height: 8),
                if (entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      s.noAttentionItems,
                      style: TextStyle(color: colors.muted, fontSize: 13),
                    ),
                  ),
                for (final file in entries)
                  ConsoleRow(
                    key: ValueKey(file.stamp),
                    title:
                        file.title ??
                        [
                          sizeLabel(file.bytes, unknown: s.unknownSize),
                          localTime(file.modified),
                        ].where((part) => part.isNotEmpty).join(' · '),
                    icon: file.attentionReason != null
                        ? Icons.warning_amber_rounded
                        : Icons.inventory_2_outlined,
                    iconColor: file.attentionReason != null
                        ? colors.statusWarning
                        : colors.muted,
                    badges: [
                      if (file.store != null)
                        StatusBadge(
                          file.account != null
                              ? '${file.store} · ${file.account}'
                              : file.store!,
                        ),
                      if (file.localizedAttentionReason(s) case final reason?)
                        StatusBadge(reason, color: colors.statusWarning),
                    ],
                    subtitle: [
                      if (file.productId != null) file.productId!,
                      if (file.title != null)
                        sizeLabel(file.bytes, unknown: s.unknownSize),
                      if (file.title != null &&
                          localTime(file.modified).isNotEmpty)
                        localTime(file.modified),
                      'vnv-${file.id}-${file.sha256}',
                    ].join(' · '),
                    actions: [
                      ConsoleActionButton.prepared(
                        s.installAsGame,
                        Icons.drive_file_move_outlined,
                        () => _preparePromote(context, ref, file, patch: false),
                        primary: true,
                      ),
                      ConsoleActionButton.prepared(
                        s.applyPatch,
                        Icons.layers_outlined,
                        () => _preparePromote(context, ref, file, patch: true),
                      ),
                      ConsoleActionButton(
                        s.verify,
                        Icons.verified_outlined,
                        () => _verify(context, ref, file),
                      ),
                      ConsoleActionButton.prepared(
                        s.delete,
                        Icons.delete_outline,
                        () => _prepareRemove(context, ref, file),
                        destructive: true,
                      ),
                    ],
                  ),
                if (page > 1 || result.more)
                  ConsolePageBar(
                    label: s.pageNumber(page: page),
                    onPrevious: page > 1 ? () => onPageChanged(page - 1) : null,
                    onNext: result.more ? () => onPageChanged(page + 1) : null,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
