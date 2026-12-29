import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/formatting.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../downloads/downloads_controller.dart';
import 'settings_chrome.dart';

double? _usageRatio(num? total, num? free) {
  if (total == null || free == null || total <= 0 || free < 0) return null;
  final used = (total - free).clamp(0, total);
  return used / total;
}

/// Tag-free Settings section showing library & inbox disk usage,
/// `Scan Library`, and validated Playnite JSON Match Import.
class StorageSection extends ConsumerWidget {
  const StorageSection({super.key});

  Future<void> _scan(BuildContext context, WidgetRef ref) async {
    final result = await ref
        .read(downloadsControllerProvider.notifier)
        .scanLibrary();
    if (!context.mounted) return;
    notifyMessage(
      context,
      context.t.libraryScanned(count: result.count ?? 0),
    );
  }

  Future<Future<void> Function()?> _prepareImport(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final s = context.t;
    final input = await promptInput(
      context,
      title: s.importMatches,
      label: s.playniteMatchesLabel,
      hint: s.playniteMatchesHint,
      lines: 6,
      validate: (value) {
        try {
          parsePlayniteMatches(value);
          return null;
        } on FormatException {
          return s.invalidMatches;
        }
      },
    );
    if (input == null) return null;
    final matches = parsePlayniteMatches(input);
    return () async {
      final result = await ref
          .read(downloadsControllerProvider.notifier)
          .importPlayniteMatches(matches);
      if (!context.mounted) return;
      notifyMessage(
        context,
        context.t.matchesImported(count: result.count ?? 0),
      );
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.t;
    final colors = AppColors.of(context);
    final overviewAsync = ref.watch(adminOverviewProvider);
    final inboxAsync = ref.watch(adminInboxProvider(1));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupLabel(s.storage, first: true),
        SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: ConsoleFetch(
                value: overviewAsync,
                onRetry: () => ref.invalidate(adminOverviewProvider),
                builder: (overview) {
                  final ratio = _usageRatio(
                    overview.storage.bytes,
                    overview.storage.freeBytes,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SettingsRow(
                        padding: EdgeInsets.zero,
                        title: s.storageCapacity(
                          total: sizeLabel(
                            overview.storage.bytes,
                            unknown: s.unknownSize,
                          ),
                          free: sizeLabel(
                            overview.storage.freeBytes,
                            unknown: s.unknownSize,
                          ),
                        ),
                        subtitle: s.library,
                        actions: [
                          ConsoleActionButton.prepared(
                            s.importMatches,
                            null,
                            () => _prepareImport(context, ref),
                          ),
                          ConsoleActionButton(
                            s.scanLibrary,
                            null,
                            () => _scan(context, ref),
                            primary: true,
                          ),
                        ],
                      ),
                      if (ratio != null) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: ratio,
                            backgroundColor: colors.elevated,
                            color: colors.ink,
                            minHeight: 6,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            if (inboxAsync.asData?.value case final inbox?
                when inbox.configured)
              SettingsRow(
                title: s.needsAttention,
                subtitle: s.inboxSummary(
                  count: inbox.count,
                  size: sizeLabel(inbox.stagedBytes, unknown: s.unknownSize),
                  free: sizeLabel(inbox.freeBytes, unknown: s.unknownSize),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
