import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

class JobRow extends ConsumerWidget {
  const JobRow(this.job, {super.key});
  final Json job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.console;
    final title = job.field('label', job.field('id'));
    final submitted = localTime(job.field('submittedAt'));
    final finished = localTime(job.field('finishedAt'));
    Future<void> change({required bool cancel}) async {
      if (!await confirm(
            context,
            cancel ? text.jobCancel : text.jobRetry,
            '$title\n\n${cancel ? text.cancelWarning : text.retryWarning}',
          ) ||
          !context.mounted) {
        return;
      }
      try {
        await ref.read(backendProvider).execute(
          cancel ? Operation.cancelDownload : Operation.retryDownload,
          {'id': job.field('id')},
        );
      } finally {
        if (context.mounted) ref.invalidate(overviewProvider);
      }
    }

    return RecordRow(
      title,
      icon: switch (job['state']) {
        'complete' => Icons.check_circle_outline,
        'cancelled' => Icons.cancel_outlined,
        'failed' => Icons.error_outline,
        _ => Icons.pending_actions_outlined,
      },
      subtitle: [
        job.field('state'),
        if (submitted.isNotEmpty) submitted,
        if (finished.isNotEmpty) finished,
        if (job['bytes'] != null) sizeLabel(job['bytes']),
        if (job['sha256'] != null) 'SHA-256 ${job.field('sha256')}',
      ].join(' · '),
      actions: [
        if (job['canCancel'] == true)
          ActionButton(
            text.jobCancel,
            Icons.stop_circle_outlined,
            () => change(cancel: true),
            destructive: true,
          ),
        if (job['canRetry'] == true)
          ActionButton(
            text.jobRetry,
            Icons.refresh,
            () => change(cancel: false),
          ),
      ],
    );
  }
}
