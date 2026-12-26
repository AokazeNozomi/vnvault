import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../i18n/strings.g.dart';
import 'work_controller.dart';

class WorkView extends ConsumerWidget {
  const WorkView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(transfersControllerProvider);
    final transfers = ref.read(transfersControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.t.downloads,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 22),
        Expanded(
          child: state.queue.isEmpty
              ? Center(child: Text(context.t.noDownloads))
              : ListView(
                  children: [
                    for (final task in state.queue)
                      Card(
                        child: ListTile(
                          title: Text(task.title),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                task.patch.isEmpty
                                    ? context.t.baseGame
                                    : task.patch,
                              ),
                              if (task.entry == state.active)
                                LinearProgressIndicator(value: state.progress)
                              else if (task.paused && task.saveRecovery)
                                Text(context.t.saveRecoveryRequired)
                              else
                                Text(
                                  task.paused
                                      ? context.t.pausedAfterError
                                      : context.t.queued,
                                ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (task.paused)
                                IconButton(
                                  tooltip: context.t.retry,
                                  icon: const Icon(Icons.replay),
                                  onPressed: () => transfers.enqueue(
                                    entry: task.entry,
                                    title: task.title,
                                    patch: task.patch,
                                  ),
                                ),
                              IconButton(
                                tooltip: context.t.cancel,
                                icon: const Icon(Icons.close),
                                onPressed: () => transfers.cancel(task.entry),
                              ),
                            ],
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
