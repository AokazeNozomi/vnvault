import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/admin_chrome.dart';
import '../../ui/external_links.dart';
import 'credential_text.dart';

/// Compact callout card showing credential instructions and safe HTTPS links.
class CredentialGuideCard extends ConsumerWidget {
  const CredentialGuideCard(this.guide, {super.key});

  final CredentialGuide guide;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: soft,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          guide.instructions,
          style: const TextStyle(color: ink, fontSize: 13),
        ),
        for (final link in guide.links) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('credential-link-${link.url}'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              onPressed: () => openExternalHttpsUrl(ref, link.uri),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(link.label),
            ),
          ),
          SelectableText(
            link.url,
            style: const TextStyle(color: secondary, fontSize: 12),
          ),
        ],
      ],
    ),
  );
}
