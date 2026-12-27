import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../../ui/error_reason.dart';
import 'overview_controller.dart';
import 'overview_model.dart';

class JobRow extends ConsumerWidget {
  const JobRow(this.job, {super.key});
  final AdminJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.overview;
    final submitted = localTime(job.submittedAt);
    final finished = localTime(job.finishedAt);

    Future<Future<void> Function()?> prepareChange({
      required bool cancel,
    }) async {
      final approved = await confirm(
        context,
        cancel ? text.jobCancel : text.jobRetry,
        '${job.label}\n\n${cancel ? text.cancelWarning : text.retryWarning}',
      );
      if (!approved) return null;
      return () => ref
          .read(overviewControllerProvider.notifier)
          .changeJob(job.id, cancel: cancel);
    }

    return RecordRow(
      job.label,
      icon: switch (job.state) {
        'complete' => Icons.check_circle_outline,
        'cancelled' => Icons.cancel_outlined,
        'failed' => Icons.error_outline,
        _ => Icons.pending_actions_outlined,
      },
      subtitle: [
        job.state,
        if (job.state == 'failed') ?localizedDownloadFailure(job.reason),
        if (submitted.isNotEmpty) submitted,
        if (finished.isNotEmpty) finished,
        if (job.bytes != null)
          sizeLabel(job.bytes, unknown: t.common.unknownSize),
        if (job.sha256 != null) text.sha256Prefix(hash: job.sha256!),
      ].join(' · '),
      actions: [
        if (job.canCancel)
          ActionButton.prepared(
            text.jobCancel,
            Icons.stop_circle_outlined,
            () => prepareChange(cancel: true),
            destructive: true,
          ),
        if (job.canRetry)
          ActionButton.prepared(
            text.jobRetry,
            Icons.refresh,
            () => prepareChange(cancel: false),
          ),
      ],
    );
  }
}
