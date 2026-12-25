import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

final _reservedName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);
final _unsafeName = RegExp(r'[\x00-\x1f\\:*?"<>|]');

bool _validTargetName(String name) =>
    name.isNotEmpty &&
    name.length <= 255 &&
    !name.contains('/') &&
    !_unsafeName.hasMatch(name) &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !_reservedName.hasMatch(name);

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

  Future<void> promote(Json file, {required bool patch}) async {
    final text = t.console;
    final payload = await _promptPromotion(context, file, patch: patch);
    if (payload == null || !mounted) return;
    await ref.read(backendProvider).execute(Operation.promoteStaged, payload);
    if (!mounted) return;
    ref.invalidate(overviewProvider);
    if (!patch) ref.invalidate(gamesProvider);
    notify(context, text.promoted);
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
                      text.promoteGame,
                      Icons.drive_file_move_outlined,
                      () => promote(file, patch: false),
                      primary: true,
                    ),
                    ActionButton(
                      text.promotePatch,
                      Icons.layers_outlined,
                      () => promote(file, patch: true),
                    ),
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

Future<Json?> _promptPromotion(
  BuildContext context,
  Json file, {
  required bool patch,
}) async {
  final text = t.console;
  var targetName = '';
  var entryIdText = '';
  final key = GlobalKey<FormState>();
  return showDialog<Json>(
    context: context,
    builder: (context) {
      void accept() {
        if (!key.currentState!.validate()) return;
        Navigator.pop(context, {
          for (final field in ['id', 'sha256', 'stamp']) field: file[field],
          'destinationKind': patch ? 'patch' : 'game',
          'targetName': targetName.trim(),
          if (patch) 'entryId': int.parse(entryIdText.trim()),
        });
      }

      return AlertDialog(
        title: Text(patch ? text.promotePatch : text.promoteGame),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  patch
                      ? text.promotePatchHelp
                      : text.promoteGameHelp(target: '<folder>'),
                ),
                const SizedBox(height: 16),
                if (patch) ...[
                  TextFormField(
                    autofocus: true,
                    decoration: InputDecoration(labelText: text.entryId),
                    keyboardType: TextInputType.number,
                    onChanged: (value) => entryIdText = value,
                    validator: (value) {
                      final parsed = int.tryParse((value ?? '').trim());
                      return parsed != null && parsed > 0
                          ? null
                          : text.invalidEntryId;
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  autofocus: !patch,
                  decoration: InputDecoration(labelText: text.targetFolder),
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => targetName = value,
                  onFieldSubmitted: (_) => accept(),
                  validator: (value) => _validTargetName((value ?? '').trim())
                      ? null
                      : text.invalidTargetName,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.cancel),
          ),
          FilledButton(
            onPressed: accept,
            child: Text(patch ? text.promotePatch : text.promoteGame),
          ),
        ],
      );
    },
  );
}
