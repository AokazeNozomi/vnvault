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
              ? const Center(child: Text('No pending downloads'))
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
                                task.patch.isEmpty ? 'Base game' : task.patch,
                              ),
                              if (task.entry == state.active)
                                LinearProgressIndicator(value: state.progress)
                              else
                                Text(
                                  task.paused
                                      ? 'Paused after an error'
                                      : 'Queued',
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
                                  onPressed: () => transfers.enqueue(task),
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
