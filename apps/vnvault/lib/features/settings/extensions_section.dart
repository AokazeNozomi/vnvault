import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../../ui/console_chrome.dart';
import '../connections/connection_controller.dart';
import '../extensions/add_repository_dialog.dart';
import '../extensions/credential_guide.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_controller.dart';
import '../extensions/extensions_model.dart';

/// Admin Settings section for installed extensions, metadata API keys (with
/// [CredentialGuideCard] for bundled providers only), and repository installs
/// guarded by `expectedApproval`, `expectedDigest`, and `expectedRevision`.
class ExtensionsSection extends ConsumerStatefulWidget {
  const ExtensionsSection({super.key});

  @override
  ConsumerState<ExtensionsSection> createState() => _ExtensionsSectionState();
}

class _ExtensionsSectionState extends ConsumerState<ExtensionsSection> {
  String? _selectedRepository;

  Future<Future<void> Function()?> _prepareChange(
    InstalledExtension item,
    String action,
  ) async {
    final s = context.t;
    if (item.approval.isEmpty ||
        item.revision.isEmpty ||
        item.repository.isEmpty) {
      throw AdminMessageException(s.extMissingReview);
    }
    if (action == 'remove' &&
        !await confirmAction(
          context,
          title: s.extRemoveTitle,
          message: s.extRemoveWarning(
            id: item.id,
            version: item.version,
            repository: item.repository,
          ),
          destructive: true,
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
    final s = context.t;
    if (item.sha256.isEmpty ||
        item.approval.isEmpty ||
        existing?.revision == '') {
      throw AdminMessageException(s.extMissingReview);
    }
    final hosts = item.hosts.join(', ');
    final approved = await confirmAction(
      context,
      title: s.extInstallTitle(action: label),
      message: [
        s.extTrustPrompt(id: item.id, version: item.version, url: url),
        if (hosts.isNotEmpty) s.extNetworkAccess(hosts: hosts),
        if (item.authHost != null)
          s.extCredentialDestination(host: item.authHost!),
        s.extSha256Block(digest: item.sha256),
      ].join('\n\n'),
    );
    if (!approved) return null;
    return () async {
      await ref
          .read(extensionsControllerProvider.notifier)
          .install(url: url, item: item, existing: existing);
      if (!mounted) return;
      notifyMessage(context, context.t.extInstalledNotice(id: item.id));
    };
  }

  Future<void> _openAddRepository() async {
    final addedUrl = await AddRepositoryDialog.show(context);
    if (addedUrl == null || !mounted) return;
    setState(() => _selectedRepository = addedUrl);
    notifyMessage(context, context.t.repoAddedNotice);
  }

  Future<Future<void> Function()?> _prepareRemoveRepository(String url) async {
    final s = context.t;
    final approved = await confirmAction(
      context,
      title: s.removeRepositoryTitle,
      message: s.removeRepositoryPrompt(url: url),
      destructive: true,
    );
    if (!approved) return null;
    return () async {
      await ref
          .read(extensionsControllerProvider.notifier)
          .removeRepository(url);
      if (!mounted) return;
      if (_selectedRepository == url) {
        setState(() => _selectedRepository = null);
      }
      notifyMessage(context, context.t.repoRemovedNotice);
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final canManageRepositories =
        ref.watch(hasServerConnectionProvider) &&
        ref.watch(isAdminProvider) &&
        ref.watch(connectionProvider).online;
    return ConsoleSectionCard(
      title: s.extensionsAndMetadata,
      children: [
        ConsoleFetch(
          value: ref.watch(extensionCatalogProvider),
          onRetry: () => ref.invalidate(extensionCatalogProvider),
          builder: (data) {
            final packages = {for (final e in data.extensions) e.id: e};
            final current = _selectedRepository;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (data.extensions.isEmpty)
                  Text(
                    s.noExtensionsAvailable,
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                for (final item in data.extensions)
                  ConsoleRow(
                    title: item.name,
                    icon: Icons.extension_outlined,
                    iconColor: item.enabled ? colors.statusReady : colors.muted,
                    badges: [
                      StatusBadge(
                        item.enabled ? s.extEnabled : s.extDisabled,
                        color: item.enabled ? colors.statusReady : colors.muted,
                      ),
                    ],
                    subtitle: '${item.kind} · ${item.version}',
                    actions: [
                      if (item.kind == 'metadata')
                        _MetadataCredentialButton(item),
                      if (item.enabled)
                        ConsoleActionButton.prepared(
                          s.extDisable,
                          Icons.pause,
                          () => _prepareChange(item, 'disable'),
                        )
                      else
                        ConsoleActionButton.prepared(
                          s.extEnable,
                          Icons.play_arrow,
                          () => _prepareChange(item, 'enable'),
                        ),
                      ConsoleActionButton.prepared(
                        s.remove,
                        Icons.delete_outline,
                        () => _prepareChange(item, 'remove'),
                        destructive: true,
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      s.repositories,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('add-repository-button'),
                      onPressed: canManageRepositories
                          ? _openAddRepository
                          : null,
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(s.addRepository),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  s.repositoriesSubtitle,
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final url in data.repositories)
                      ChoiceChip(
                        label: Text(url),
                        selected: url == current,
                        showCheckmark: false,
                        onSelected: (enabled) => setState(
                          () => _selectedRepository = enabled ? url : null,
                        ),
                      ),
                  ],
                ),
                if (current != null && data.repositories.contains(current)) ...[
                  if (data.detailFor(current) case final detail?
                      when detail.source != 'bundled') ...[
                    const SizedBox(height: 10),
                    KeyedSubtree(
                      key: ValueKey('repo-detail-$current'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colors.elevated,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colors.hairline),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StatusBadge(
                                  detail.source == 'ui'
                                      ? s.repoSourceUi
                                      : s.repoSourceEnv,
                                ),
                                if (detail.hosts.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    s.repoHostsLine(
                                      hosts: detail.hosts.join(', '),
                                    ),
                                    style: TextStyle(
                                      color: colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (detail.removable)
                              ConsoleActionButton.prepared(
                                s.remove,
                                Icons.delete_outline,
                                () => _prepareRemoveRepository(current),
                                key: const ValueKey('remove-repository-button'),
                                destructive: true,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  ConsoleFetch(
                    value: ref.watch(extensionRepositoryProvider(current)),
                    onRetry: () =>
                        ref.invalidate(extensionRepositoryProvider(current)),
                    builder: (result) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (result.extensions.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              s.noExtensionsAvailable,
                              style: TextStyle(
                                color: colors.muted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        for (final item in result.extensions)
                          _RepositoryExtensionRow(
                            url: current,
                            item: item,
                            installed: packages[item.id],
                            onPrepareInstall: _prepareInstall,
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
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
    final s = context.t;
    if (!extensionCanConfigureCredential(extension)) {
      return const SizedBox.shrink();
    }
    final metadata = extension.isJsonMetadataExport;
    final isConfigured = extension.configured;
    final description = extensionCredentialDescription(extension, s);

    Future<Future<void> Function()?> prepareEdit({required bool clear}) async {
      if (clear) {
        final approved = await confirmAction(
          context,
          title: s.clearCredential,
          message: s.extDisconnectPrompt(
            id: extension.id,
            description: description,
          ),
          destructive: true,
        );
        if (!approved) return null;
        return () => ref
            .read(extensionsControllerProvider.notifier)
            .setCredential(extension, '');
      }
      final guide = extensionCredentialGuide(extension, s);
      final value = await promptInput(
        context,
        title: s.extConnectTitle(id: extension.id),
        label: extensionCredentialLabel(extension, s),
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
        ConsoleActionButton.prepared(
          metadata
              ? (isConfigured ? s.replaceMetadata : s.importMetadata)
              : isConfigured
              ? s.replaceCredential
              : s.connect,
          Icons.key_outlined,
          () => prepareEdit(clear: false),
        ),
        if (isConfigured)
          ConsoleActionButton.prepared(
            s.disconnect,
            Icons.link_off,
            () => prepareEdit(clear: true),
            destructive: true,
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
    final s = context.t;
    final package = installed;
    final label = package == null
        ? s.install
        : package.repository != url
        ? s.extDifferentSource
        : package.approval == item.approval
        ? s.installed
        : s.extUpdate;
    final blocked = label == s.installed || label == s.extDifferentSource;
    return ConsoleRow(
      title: item.name,
      icon: Icons.inventory_2_outlined,
      subtitle: '${item.id} · ${item.version}',
      actions: [
        ConsoleActionButton.prepared(
          label,
          Icons.download_outlined,
          blocked ? null : () => onPrepareInstall(url, item, label, package),
        ),
      ],
    );
  }
}
