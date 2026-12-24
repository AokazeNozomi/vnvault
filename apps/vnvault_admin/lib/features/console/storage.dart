import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

class StorageView extends ConsumerStatefulWidget {
  const StorageView({super.key});

  @override
  ConsumerState<StorageView> createState() => _StorageState();
}

class _StorageState extends ConsumerState<StorageView> {
  int page = 1;

  Future<void> check(Json file, {required bool remove}) async {
    final text = t.console;
    if (remove &&
        (!await confirm(
              context,
              text.removeStaged,
              '${text.removeWarning(size: sizeLabel(file['bytes']))}\n\nSHA-256\n${file.field('sha256')}',
            ) ||
            !mounted)) {
      return;
    }

    final response = await ref.read(backendProvider).execute(
      remove ? Operation.removeStaged : Operation.verifyStaged,
      {
        for (final key in ['id', 'sha256', 'stamp']) key: file[key],
      },
    );
    if (!mounted) return;
    final ok = response['ok'] == true;
    if (remove && !ok) throw StateError('Deletion failed');
    if (remove) {
      ref.invalidate(inboxProvider);
      ref.invalidate(overviewProvider);
      if (page > 1) setState(() => page = 1);
    }
    notify(
      context,
      remove
          ? text.removed
          : ok
          ? text.verified
          : text.damaged,
      error: !ok,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = t.console;
    final provider = inboxProvider(page);
    return Pane(
      text.inbox,
      subtitle: text.inboxHelp,
      children: [
        Fetch(ref.watch(provider), () => ref.invalidate(provider), (result) {
          if (result['configured'] != true) return Text(text.inboxUnavailable);
          final entries = result.rows('items');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                text.inboxSummary(
                  count: result.field('count', '0'),
                  size: sizeLabel(result['stagedBytes']),
                  free: sizeLabel(result['freeBytes']),
                ),
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty) Text(text.inboxEmpty),
              for (final file in entries)
                RecordRow(
                  '${sizeLabel(file['bytes'])} · ${localTime(file.field('modified'))}',
                  key: ValueKey(file.field('stamp')),
                  icon: Icons.inventory_2_outlined,
                  subtitle: 'vnv-${file.field('id')}-${file.field('sha256')}',
                  actions: [
                    ActionButton(
                      text.verify,
                      Icons.verified_outlined,
                      () => check(file, remove: false),
                    ),
                    ActionButton(
                      text.removeStaged,
                      Icons.delete_outline,
                      () => check(file, remove: true),
                      destructive: true,
                    ),
                  ],
                ),
              Row(
                children: [
                  Expanded(child: Text(text.pageNumber(page: page))),
                  IconButton(
                    tooltip: text.previousPage,
                    onPressed: page > 1 ? () => setState(() => page--) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  IconButton(
                    tooltip: text.nextPage,
                    onPressed: result['more'] == true
                        ? () => setState(() => page++)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          );
        }),
      ],
    );
  }
}
