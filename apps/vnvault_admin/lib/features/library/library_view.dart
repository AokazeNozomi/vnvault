import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import 'library_controller.dart';
import 'title_details_dialog.dart';

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({super.key});
  @override
  ConsumerState<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends ConsumerState<LibraryView> {
  int offset = 0;
  String filter = '';

  Future<void> _scan() async {
    final result = await ref.read(libraryControllerProvider.notifier).rescan();
    if (!mounted) return;
    setState(() => offset = 0);
    notify(context, t.library.scanned(count: result.count ?? 0));
  }

  Future<Future<void> Function()?> _prepareImport() async {
    final text = t.library;
    final input = await prompt(
      context,
      text.importMatches,
      text.playniteMatchesLabel,
      hint: text.playniteMatchesHint,
      lines: 6,
      validate: (value) {
        try {
          parsePlayniteMatches(value);
          return null;
        } on FormatException {
          return text.invalidMatches;
        }
      },
    );
    if (input == null) return null;
    final matches = parsePlayniteMatches(input);
    return () async {
      final result = await ref
          .read(libraryControllerProvider.notifier)
          .importMatches(matches);
      if (!mounted) return;
      notify(context, text.imported(count: result.count ?? 0));
    };
  }

  @override
  Widget build(BuildContext context) {
    final text = t.library;
    final provider = gamesProvider(offset);
    return Pane(
      text.indexedGames,
      actions: [
        ActionButton.prepared(
          text.importMatches,
          Icons.file_upload_outlined,
          _prepareImport,
        ),
        ActionButton(text.scan, Icons.manage_search, _scan, primary: true),
      ],
      children: [
        TextField(
          onChanged: (value) =>
              setState(() => filter = value.toLowerCase().trim()),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: text.filterHint,
          ),
        ),
        const SizedBox(height: 18),
        Fetch(ref.watch(provider), () => ref.invalidate(provider), (games) {
          final visible = games
              .where(
                (g) => '${g.title} ${g.folder}'.toLowerCase().contains(filter),
              )
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (visible.isEmpty)
                Text(
                  games.isEmpty && offset == 0 ? text.noGames : t.common.empty,
                ),
              for (final entry in visible)
                RecordRow(
                  entry.title,
                  icon: Icons.book_outlined,
                  subtitle: '${entry.folder} / ${entry.executable}',
                  actions: [
                    if (entry.id != null)
                      OutlinedButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) =>
                              TitleDetailsDialog(entry, entryId: entry.id!),
                        ),
                        icon: const Icon(Icons.tune, size: 18),
                        label: Text(text.manage),
                      ),
                  ],
                ),
              const Divider(),
              PageBar(
                label: text.pageShown(
                  page: offset ~/ 100 + 1,
                  count: visible.length,
                ),
                onPrevious: offset > 0
                    ? () => setState(() => offset -= 100)
                    : null,
                onNext: games.length == 100
                    ? () => setState(() => offset += 100)
                    : null,
              ),
            ],
          );
        }),
      ],
    );
  }
}
