import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../auth/connect_server_dialog.dart';
import '../downloads/downloads_model.dart';
import 'work_controller.dart';

class WorkView extends ConsumerWidget {
  const WorkView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final t = context.t;
    final hasServer = ref.watch(hasServerConnectionProvider);
    final auth = ref.watch(optionalAuthControllerProvider);
    final openConnect =
        ref.watch(openConnectDialogProvider) ??
        (auth == null
            ? null
            : () => ConnectServerDialog.show(context, auth: auth));

    if (!hasServer) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.downloads,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: colors.ink,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    t.connectForDownloads,
                    style: TextStyle(color: colors.muted, fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  if (openConnect != null) ...[
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: openConnect,
                      child: Text(t.connectServer),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    final state = ref.watch(transfersControllerProvider);
    final transfers = ref.read(transfersControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.downloads,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: state.queue.isEmpty
              ? Center(
                  child: Text(
                    t.noDownloads,
                    style: TextStyle(color: colors.muted, fontSize: 14),
                  ),
                )
              : ListView(
                  children: [
                    for (final task in state.queue)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          child: ListTile(
                            title: Text(task.title),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  task.patch.isEmpty ? t.baseGame : task.patch,
                                ),
                                if (task.entry == state.active) ...[
                                  LinearProgressIndicator(
                                    value: state.progress,
                                  ),
                                  if (formatTransferProgress(
                                        progress: state.progress,
                                        downloadedBytes: state.downloadedBytes,
                                        totalBytes: state.totalBytes,
                                        strings: t,
                                      )
                                      case final details
                                      when details.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        details,
                                        style: TextStyle(
                                          color: colors.muted,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                ]
                                else if (task.paused && task.saveRecovery)
                                  Text(t.saveRecoveryRequired)
                                else
                                  Text(
                                    task.paused ? t.pausedAfterError : t.queued,
                                  ),
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (task.paused)
                                  IconButton(
                                    tooltip: t.retry,
                                    icon: const Icon(Icons.replay),
                                    onPressed: () => transfers.enqueue(
                                      entry: task.entry,
                                      title: task.title,
                                      patch: task.patch,
                                    ),
                                  ),
                                IconButton(
                                  tooltip: t.cancel,
                                  icon: const Icon(Icons.close),
                                  onPressed: () => transfers.cancel(task.entry),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
