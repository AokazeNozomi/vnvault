import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/external_links.dart';
import '../../core/theme.dart';
import 'credential_text.dart';

/// Compact neutral callout card showing credential setup guidance and
/// validated HTTPS-only external links via [externalUrlLauncherProvider].
class CredentialGuideCard extends ConsumerWidget {
  const CredentialGuideCard(this.guide, {super.key});

  final CredentialGuide guide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final launchUrl = ref.read(externalUrlLauncherProvider);
    final safeLinks = [
      for (final link in guide.links)
        if (validateExternalHttpsUrl(link.url) != null) link,
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            guide.instructions,
            style: TextStyle(color: colors.ink, fontSize: 13),
          ),
          for (final link in safeLinks) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('credential-link-${link.url}'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                ),
                onPressed: () {
                  if (validateExternalHttpsUrl(link.url) != null) {
                    unawaited(launchUrl(link.url));
                  }
                },
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(link.label),
              ),
            ),
            SelectableText(
              link.url,
              style: TextStyle(color: colors.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
