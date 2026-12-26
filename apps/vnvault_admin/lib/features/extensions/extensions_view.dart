import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import '../library/metadata_lookup_dialog.dart';
import 'credential_button.dart';
import 'extensions_controller.dart';

class ExtensionView extends ConsumerStatefulWidget {
  const ExtensionView({super.key});
  @override
  ConsumerState<ExtensionView> createState() => _ExtensionViewState();
}

class _ExtensionViewState extends ConsumerState<ExtensionView> {
  String? repository;

  Future<Future<void> Function()?> _prepareChange(
    InstalledExtension item,
    String action,
  ) async {
    final text = t.extensions;
    if (item.approval.isEmpty ||
        item.revision.isEmpty ||
        item.repository.isEmpty) {
      throw StateError(text.missingReview);
    }
    if (action == 'remove' &&
        !await confirm(
          context,
          text.removeTitle,
          text.removeWarning(
            id: item.id,
            version: item.version,
            repository: item.repository,
          ),
        )) {
      return null;
    }
    return () =>
        ref.read(extensionsControllerProvider.notifier).configure(item, action);
  }

  Future<Future<void> Function()?> _prepareInstall(
    String url,
    RepositoryExtension item,
    String label,
    InstalledExtension? existing,
  ) async {
    final text = t.extensions;
    if (item.sha256.isEmpty ||
        item.approval.isEmpty ||
        existing?.revision == '') {
      throw StateError(text.missingReview);
    }
    final hosts = item.hosts.join(', ');
    final approved = await confirm(
      context,
      text.installTitle(action: label),
      [
        text.trustPrompt(id: item.id, version: item.version, url: url),
        if (hosts.isNotEmpty) text.networkAccess(hosts: hosts),
        if (item.authHost != null)
          text.credentialDestination(host: item.authHost!),
        text.sha256Block(digest: item.sha256),
      ].join('\n\n'),
    );
    if (!approved) return null;
    return () async {
      await ref
          .read(extensionsControllerProvider.notifier)
          .install(url: url, item: item, existing: existing);
      if (!mounted) return;
      notify(context, text.installedNotice(id: item.id));
    };
  }

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    return Fetch(
      ref.watch(extensionsProvider),
      () => ref.invalidate(extensionsProvider),
      (data) {
        final installed = data.extensions;
        final packages = {for (final e in installed) e.id: e};
        final urls = data.repositories;
        final current = repository;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Pane(
              text.installedExtensions,
              children: [
                if (installed.isEmpty) Text(text.installFirst),
                for (final item in installed)
                  RecordRow(
                    item.name,
                    icon: Icons.extension_outlined,
                    subtitle:
                        '${item.kind} · ${item.version} · ${item.enabled ? text.enabled : text.disabled}',
                    actions: [
                      if (item.kind == 'metadata') CredentialButton(item),
                      if (item.supportsLookup)
                        OutlinedButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => MetadataLookupDialog(
                              provider: item.id,
                              name: item.name,
                            ),
                          ),
                          child: Text(t.library.lookup),
                        ),
                      if (item.enabled)
                        ActionButton.prepared(
                          text.disable,
                          Icons.pause,
                          () => _prepareChange(item, 'disable'),
                        )
                      else
                        ActionButton.prepared(
                          text.enable,
                          Icons.play_arrow,
                          () => _prepareChange(item, 'enable'),
                        ),
                      ActionButton.prepared(
                        text.remove,
                        Icons.delete_outline,
                        () => _prepareChange(item, 'remove'),
                        destructive: true,
                      ),
                    ],
                  ),
              ],
            ),
            Pane(
              text.repositories,
              subtitle: text.repositoriesSubtitle,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final url in urls)
                      ChoiceChip(
                        label: Text(url),
                        selected: url == current,
                        onSelected: (enabled) =>
                            setState(() => repository = enabled ? url : null),
                      ),
                  ],
                ),
                if (current != null && urls.contains(current))
                  Fetch(
                    ref.watch(repositoryProvider(current)),
                    () => ref.invalidate(repositoryProvider(current)),
                    (result) {
                      final items = result.extensions;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (items.isEmpty) Text(text.noExtensions),
                          for (final item in items)
                            Builder(
                              builder: (context) {
                                final package = packages[item.id];
                                final label = package == null
                                    ? text.install
                                    : package.repository != current
                                    ? text.differentSource
                                    : package.approval == item.approval
                                    ? text.installed
                                    : text.update;
                                final blocked =
                                    label == text.installed ||
                                    label == text.differentSource;
                                return RecordRow(
                                  item.name,
                                  icon: Icons.inventory_2_outlined,
                                  subtitle: '${item.id} · ${item.version}',
                                  actions: [
                                    ActionButton.prepared(
                                      label,
                                      Icons.download_outlined,
                                      blocked
                                          ? null
                                          : () => _prepareInstall(
                                              current,
                                              item,
                                              label,
                                              package,
                                            ),
                                    ),
                                  ],
                                );
                              },
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
