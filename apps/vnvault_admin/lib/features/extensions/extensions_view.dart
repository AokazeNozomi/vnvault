import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/extension_models.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../../ui/error_reason.dart';
import 'credential_guide.dart';
import 'credential_text.dart';
import 'extensions_controller.dart';
import 'extensions_model.dart';

class ExtensionView extends ConsumerStatefulWidget {
  const ExtensionView({required this.onLookupMetadata, super.key});

  final void Function(BuildContext context, InstalledExtension extension)
  onLookupMetadata;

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
      throw AdminMessageException(text.missingReview);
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
      throw AdminMessageException(text.missingReview);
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
  Widget build(BuildContext context) => Fetch(
    ref.watch(extensionsProvider),
    () => ref.invalidate(extensionsProvider),
    (data) {
      final packages = {for (final e in data.extensions) e.id: e};
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InstalledExtensionsPane(
            installed: data.extensions,
            onLookupMetadata: (item) => widget.onLookupMetadata(context, item),
            onPrepareChange: _prepareChange,
          ),
          _RepositoriesPane(
            urls: data.repositories,
            selected: repository,
            packages: packages,
            onSelect: (url) => setState(() => repository = url),
            onPrepareInstall: _prepareInstall,
          ),
        ],
      );
    },
  );
}

class _InstalledExtensionsPane extends StatelessWidget {
  const _InstalledExtensionsPane({
    required this.installed,
    required this.onLookupMetadata,
    required this.onPrepareChange,
  });

  final List<InstalledExtension> installed;
  final ValueChanged<InstalledExtension> onLookupMetadata;
  final Future<Future<void> Function()?> Function(
    InstalledExtension item,
    String action,
  )
  onPrepareChange;

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    return Pane(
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
              if (item.kind == 'metadata') _MetadataCredentialButton(item),
              if (item.supportsLookup)
                OutlinedButton(
                  onPressed: () => onLookupMetadata(item),
                  child: Text(t.library.lookup),
                ),
              if (item.enabled)
                ActionButton.prepared(
                  text.disable,
                  Icons.pause,
                  () => onPrepareChange(item, 'disable'),
                )
              else
                ActionButton.prepared(
                  text.enable,
                  Icons.play_arrow,
                  () => onPrepareChange(item, 'enable'),
                ),
              ActionButton.prepared(
                text.remove,
                Icons.delete_outline,
                () => onPrepareChange(item, 'remove'),
                destructive: true,
              ),
            ],
          ),
      ],
    );
  }
}

class _MetadataCredentialButton extends ConsumerWidget {
  const _MetadataCredentialButton(this.extension);

  final InstalledExtension extension;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.extensions;
    if (!extensionCanConfigureCredential(extension)) {
      return const SizedBox.shrink();
    }
    final metadata = extension.isLocalMetadataExport;
    final isConfigured = extension.configured;
    final description = extensionCredentialDescription(extension);

    Future<Future<void> Function()?> prepareEdit({required bool clear}) async {
      if (clear) {
        final approved = await confirm(
          context,
          text.clearCredential,
          text.disconnectPrompt(id: extension.id, description: description),
        );
        if (!approved) return null;
        return () => ref
            .read(extensionsControllerProvider.notifier)
            .setCredential(extension, '');
      }
      final guide = extensionCredentialGuide(extension);
      final value = await prompt(
        context,
        text.connectTitle(id: extension.id),
        extensionCredentialLabel(extension),
        description: description,
        help: guide == null ? null : CredentialGuideCard(guide),
        secret: true,
      );
      if (value == null) return null;
      return () => ref
          .read(extensionsControllerProvider.notifier)
          .setCredential(extension, value);
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionButton.prepared(
          metadata
              ? (isConfigured ? text.replaceMetadata : text.importMetadata)
              : isConfigured
              ? text.replaceCredential
              : text.connect,
          Icons.key_outlined,
          () => prepareEdit(clear: false),
        ),
        if (isConfigured)
          ActionButton.prepared(
            text.disconnect,
            Icons.link_off,
            () => prepareEdit(clear: true),
            destructive: true,
          ),
      ],
    );
  }
}

class _RepositoriesPane extends ConsumerWidget {
  const _RepositoriesPane({
    required this.urls,
    required this.selected,
    required this.packages,
    required this.onSelect,
    required this.onPrepareInstall,
  });

  final List<String> urls;
  final String? selected;
  final Map<String, InstalledExtension> packages;
  final ValueChanged<String?> onSelect;
  final Future<Future<void> Function()?> Function(
    String url,
    RepositoryExtension item,
    String label,
    InstalledExtension? existing,
  )
  onPrepareInstall;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.extensions;
    final current = selected;
    return Pane(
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
                onSelected: (enabled) => onSelect(enabled ? url : null),
              ),
          ],
        ),
        if (current != null && urls.contains(current))
          Fetch(
            ref.watch(repositoryProvider(current)),
            () => ref.invalidate(repositoryProvider(current)),
            (result) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result.extensions.isEmpty) Text(text.noExtensions),
                for (final item in result.extensions)
                  _RepositoryExtensionRow(
                    url: current,
                    item: item,
                    installed: packages[item.id],
                    onPrepareInstall: onPrepareInstall,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RepositoryExtensionRow extends StatelessWidget {
  const _RepositoryExtensionRow({
    required this.url,
    required this.item,
    required this.installed,
    required this.onPrepareInstall,
  });

  final String url;
  final RepositoryExtension item;
  final InstalledExtension? installed;
  final Future<Future<void> Function()?> Function(
    String url,
    RepositoryExtension item,
    String label,
    InstalledExtension? existing,
  )
  onPrepareInstall;

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    final package = installed;
    final label = package == null
        ? text.install
        : package.repository != url
        ? text.differentSource
        : package.approval == item.approval
        ? text.installed
        : text.update;
    final blocked = label == text.installed || label == text.differentSource;
    return RecordRow(
      item.name,
      icon: Icons.inventory_2_outlined,
      subtitle: '${item.id} · ${item.version}',
      actions: [
        ActionButton.prepared(
          label,
          Icons.download_outlined,
          blocked ? null : () => onPrepareInstall(url, item, label, package),
        ),
      ],
    );
  }
}
