import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../../ui/error_reason.dart';
import 'promote_dialog.dart';
import 'storage_controller.dart';
import 'storage_model.dart';

class StorageView extends ConsumerStatefulWidget {
  const StorageView({super.key});

  @override
  ConsumerState<StorageView> createState() => _StorageViewState();
}

class _StorageViewState extends ConsumerState<StorageView> {
  int page = 1;

  Future<void> _verify(StagedFile file) async {
    final ok = await ref
        .read(storageControllerProvider.notifier)
        .checkStaged(file, remove: false);
    if (!mounted) return;
    notify(context, ok ? t.storage.verified : t.storage.damaged, error: !ok);
  }

  Future<Future<void> Function()?> _prepareRemove(StagedFile file) async {
    final text = t.storage;
    final size = sizeLabel(file.bytes, unknown: t.common.unknownSize);
    final approved = await confirm(
      context,
      text.removeStaged,
      '${text.removeWarning(size: size)}\n\nSHA-256\n${file.sha256}',
    );
    if (!approved) return null;
    return () async {
      final ok = await ref
          .read(storageControllerProvider.notifier)
          .checkStaged(file, remove: true);
      if (!mounted) return;
      if (!ok) throw AdminMessageException(text.deletionFailed);
      if (page > 1) setState(() => page = 1);
      notify(context, text.removed);
    };
  }

  Future<Future<void> Function()?> _preparePromote(
    StagedFile file, {
    required bool patch,
  }) async {
    final request = await showPromoteDialog(context, file, patch: patch);
    if (request == null) return null;
    return () async {
      await ref.read(storageControllerProvider.notifier).promoteStaged(request);
      if (!mounted) return;
      notify(context, t.storage.promoted);
    };
  }

  @override
  Widget build(BuildContext context) {
    final text = t.storage;
    final provider = inboxProvider(page);
    return Pane(
      text.inbox,
      subtitle: text.inboxHelp,
      children: [
        Fetch(ref.watch(provider), () => ref.invalidate(provider), (result) {
          if (!result.configured) return Text(text.inboxUnavailable);
          final entries = result.items;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                text.inboxSummary(
                  count: result.count,
                  size: sizeLabel(
                    result.stagedBytes,
                    unknown: t.common.unknownSize,
                  ),
                  free: sizeLabel(
                    result.freeBytes,
                    unknown: t.common.unknownSize,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty) Text(text.inboxEmpty),
              for (final file in entries)
                RecordRow(
                  [
                    sizeLabel(file.bytes, unknown: t.common.unknownSize),
                    localTime(file.modified),
                  ].where((part) => part.isNotEmpty).join(' · '),
                  key: ValueKey(file.stamp),
                  icon: Icons.inventory_2_outlined,
                  subtitle: 'vnv-${file.id}-${file.sha256}',
                  actions: [
                    ActionButton.prepared(
                      text.promoteGame,
                      Icons.drive_file_move_outlined,
                      () => _preparePromote(file, patch: false),
                      primary: true,
                    ),
                    ActionButton.prepared(
                      text.promotePatch,
                      Icons.layers_outlined,
                      () => _preparePromote(file, patch: true),
                    ),
                    ActionButton(
                      text.verify,
                      Icons.verified_outlined,
                      () => _verify(file),
                    ),
                    ActionButton.prepared(
                      text.removeStaged,
                      Icons.delete_outline,
                      () => _prepareRemove(file),
                      destructive: true,
                    ),
                  ],
                ),
              PageBar(
                label: t.common.pageNumber(page: page),
                onPrevious: page > 1 ? () => setState(() => page--) : null,
                onNext: result.more ? () => setState(() => page++) : null,
              ),
            ],
          );
        }),
      ],
    );
  }
}
