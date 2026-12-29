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
import 'settings_chrome.dart';

enum ExtensionsSubTab { installed, browse, repositories }

/// Tag-free Settings tab for installed extensions (with inline updates & Edit
/// mode), browsing/installing from configured repositories, and managing
/// third-party HTTPS extension sources.
class ExtensionsSection extends ConsumerStatefulWidget {
  const ExtensionsSection({
    this.initialSubTab = ExtensionsSubTab.installed,
    super.key,
  });

  final ExtensionsSubTab initialSubTab;

  @override
  ConsumerState<ExtensionsSection> createState() => _ExtensionsSectionState();
}

class _ExtensionsSectionState extends ConsumerState<ExtensionsSection> {
  late ExtensionsSubTab _subTab = widget.initialSubTab;
  bool _editing = false;
  bool _disarmScheduled = false;
  bool _clearBrowseScheduled = false;
  String? _selectedBrowseRepo;

  void _disarmEdit() {
    if (!_editing || _disarmScheduled) return;
    _disarmScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disarmScheduled = false;
      if (mounted && _editing) setState(() => _editing = false);
    });
  }

  void _clearMissingBrowseRepo(String missingUrl) {
    if (_clearBrowseScheduled || _selectedBrowseRepo != missingUrl) return;
    _clearBrowseScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearBrowseScheduled = false;
      if (mounted && _selectedBrowseRepo == missingUrl) {
        setState(() => _selectedBrowseRepo = null);
      }
    });
  }

  @override
  void didUpdateWidget(ExtensionsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSubTab != widget.initialSubTab) {
      setState(() {
        _subTab = widget.initialSubTab;
        _editing = false;
      });
    }
  }

  void _selectSubTab(ExtensionsSubTab next) {
    if (_subTab == next && !_editing) return;
    setState(() {
      _subTab = next;
      _editing = false;
    });
  }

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
            repository: repositorySourceLabel(item.repository, s),
          ),
          destructive: true,
        )) {
      return null;
    }
    return () =>
        ref.read(extensionsControllerProvider.notifier).configure(item, action);
  }

  String _trustSummary(String url, RepositoryExtension item, Translations s) {
    final hosts = item.hosts.join(', ');
    return [
      s.extTrustPrompt(
        id: item.id,
        version: item.version,
        url: repositorySourceLabel(url, s),
      ),
      if (hosts.isNotEmpty) s.extNetworkAccess(hosts: hosts),
      if (item.authHost != null && item.authHost!.isNotEmpty)
        s.extCredentialDestination(host: item.authHost!),
      s.extSha256Block(digest: item.sha256),
    ].join('\n\n');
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
        existing?.revision == '' ||
        existing?.approval == '') {
      throw AdminMessageException(s.extMissingReview);
    }
    final approved = await confirmAction(
      context,
      title: s.extInstallTitle(action: label),
      message: _trustSummary(url, item, s),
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

  Future<Future<void> Function()?> _prepareUpdateAll(
    List<InstalledExtension> installed,
    Map<String, RepositoryExtension> updates,
  ) async {
    final s = context.t;
    final pending = <(InstalledExtension, RepositoryExtension)>[];
    for (final ext in installed) {
      final candidate = updates[ext.id];
      if (candidate == null) continue;
      if (candidate.sha256.isEmpty ||
          candidate.approval.isEmpty ||
          ext.revision.isEmpty ||
          ext.approval.isEmpty) {
        throw AdminMessageException(s.extMissingReview);
      }
      pending.add((ext, candidate));
    }
    if (pending.isEmpty) return null;
    if (pending.length == 1) {
      final (ext, candidate) = pending.single;
      return _prepareInstall(ext.repository, candidate, s.extUpdate, ext);
    }
    final message = [
      for (final (ext, candidate) in pending)
        _trustSummary(ext.repository, candidate, s),
    ].join('\n\n────────\n\n');
    final approved = await confirmAction(
      context,
      title: s.extUpdateAllTitle(count: pending.length),
      message: message,
    );
    if (!approved) return null;
    return () async {
      final notifier = ref.read(extensionsControllerProvider.notifier);
      var updated = 0;
      final failed = <String>[];
      for (final (ext, candidate) in pending) {
        try {
          await notifier.install(
            url: ext.repository,
            item: candidate,
            existing: ext,
          );
          updated++;
        } on Object catch (error) {
          if (!mounted) return;
          failed.add('${ext.id} (${errorReason(error, context.t)})');
        }
      }
      if (!mounted) return;
      if (failed.isNotEmpty) {
        notifyMessage(
          context,
          context.t.extUpdatePartialNotice(
            updated: updated,
            failed: failed.join(', '),
          ),
          error: true,
        );
      } else {
        notifyMessage(context, context.t.extUpdatedNotice(count: updated));
      }
    };
  }

  Future<void> _openAddRepository() async {
    final addedUrl = await AddRepositoryDialog.show(context);
    if (addedUrl == null || !mounted) return;
    setState(() {
      _subTab = ExtensionsSubTab.repositories;
      _editing = false;
    });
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
      if (_selectedBrowseRepo == url) {
        setState(() => _selectedBrowseRepo = null);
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
    final updates = ref.watch(extensionUpdatesProvider);

    return ConsoleFetch(
      value: ref.watch(extensionCatalogProvider),
      onRetry: () => ref.invalidate(extensionCatalogProvider),
      builder: (data) {
        if (_selectedBrowseRepo != null &&
            !data.repositories.contains(_selectedBrowseRepo)) {
          _clearMissingBrowseRepo(_selectedBrowseRepo!);
        }
        final selectedBrowseRepo =
            _selectedBrowseRepo != null &&
                data.repositories.contains(_selectedBrowseRepo)
            ? _selectedBrowseRepo
            : null;
        final hasRemovableRepo = data.repositories.any(
          (url) => data.detailFor(url)?.removable ?? false,
        );
        if ((_subTab == ExtensionsSubTab.installed && data.extensions.isEmpty) ||
            (_subTab == ExtensionsSubTab.repositories && !hasRemovableRepo)) {
          _disarmEdit();
        }
        final editingInstalled =
            _subTab == ExtensionsSubTab.installed &&
            _editing &&
            data.extensions.isNotEmpty;
        final editingRepos =
            _subTab == ExtensionsSubTab.repositories &&
            _editing &&
            hasRemovableRepo;

        final rightControls = switch (_subTab) {
          ExtensionsSubTab.installed => Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (data.extensions.isNotEmpty)
                SettingsEditButton(
                  key: const ValueKey('ext-edit-installed'),
                  editing: editingInstalled,
                  onPressed: () =>
                      setState(() => _editing = !editingInstalled),
                ),
              if (!editingInstalled && updates.isNotEmpty)
                ConsoleActionButton.prepared(
                  s.extUpdateAll,
                  null,
                  () => _prepareUpdateAll(data.extensions, updates),
                  key: const ValueKey('ext-update-all'),
                  primary: true,
                ),
            ],
          ),
          ExtensionsSubTab.browse => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colors.hairline),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String?>(
                key: const ValueKey('ext-browse-source-filter'),
                value: selectedBrowseRepo,
                isDense: true,
                dropdownColor: colors.elevated,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(s.repoAllSources),
                  ),
                  for (final url in data.repositories)
                    DropdownMenuItem<String?>(
                      value: url,
                      child: Text(repositoryShortName(url, s)),
                    ),
                ],
                onChanged: (next) =>
                    setState(() => _selectedBrowseRepo = next),
              ),
            ),
          ),
          ExtensionsSubTab.repositories => Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (hasRemovableRepo)
                SettingsEditButton(
                  key: const ValueKey('ext-edit-repos'),
                  editing: editingRepos,
                  onPressed: () => setState(() => _editing = !editingRepos),
                ),
              if (!editingRepos)
                FilledButton.icon(
                  key: const ValueKey('add-repository-button'),
                  onPressed: canManageRepositories ? _openAddRepository : null,
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(s.addRepository),
                ),
            ],
          ),
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SettingsSubTabBar<ExtensionsSubTab>(
                    items: [
                      (
                        ExtensionsSubTab.installed,
                        s.extInstalledTab,
                        const ValueKey('ext-subtab-installed'),
                      ),
                      (
                        ExtensionsSubTab.browse,
                        s.extBrowseTab,
                        const ValueKey('ext-subtab-browse'),
                      ),
                      (
                        ExtensionsSubTab.repositories,
                        s.repositories,
                        const ValueKey('ext-subtab-repos'),
                      ),
                    ],
                    selected: _subTab,
                    onSelected: _selectSubTab,
                  ),
                  rightControls,
                ],
              ),
            ),
            switch (_subTab) {
              ExtensionsSubTab.installed => _buildInstalled(
                context,
                data,
                updates,
                editingInstalled,
              ),
              ExtensionsSubTab.browse => _buildBrowse(
                context,
                data,
                selectedBrowseRepo,
              ),
              ExtensionsSubTab.repositories => _buildRepositories(
                context,
                data,
                editingRepos,
              ),
            },
          ],
        );
      },
    );
  }

  Widget _buildInstalled(
    BuildContext context,
    ExtensionCatalog data,
    Map<String, RepositoryExtension> updates,
    bool editing,
  ) {
    final s = context.t;
    final colors = AppColors.of(context);
    if (data.extensions.isEmpty) {
      return SettingsCard(
        children: [
          SettingsRow(
            title: s.noExtensionsAvailable,
            actions: [
              FilledButton(
                onPressed: () => _selectSubTab(ExtensionsSubTab.browse),
                child: Text(s.extBrowseTab),
              ),
            ],
          ),
        ],
      );
    }

    final stores = data.extensions
        .where((e) => e.kind == 'store')
        .toList(growable: false);
    final metadata = data.extensions
        .where((e) => e.kind == 'metadata')
        .toList(growable: false);
    final other = data.extensions
        .where((e) => e.kind != 'store' && e.kind != 'metadata')
        .toList(growable: false);

    Widget buildRow(InstalledExtension item) {
      final update = updates[item.id];
      final source = repositoryShortName(item.repository, s);
      final trailingMeta = [
        source,
        if (!item.enabled) s.extDisabled,
        if (item.kind == 'metadata' && item.configured) s.extApiKeyConnected,
      ].join(' · ');

      final subtitleWidget = update != null
          ? Text.rich(
              TextSpan(
                style: TextStyle(color: colors.muted, fontSize: 12),
                children: [
                  TextSpan(
                    text:
                        '${item.version} → ${update.version} ${s.extUpdateAvailable}',
                    style: TextStyle(
                      color: colors.statusWarning,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  TextSpan(text: ' · $trailingMeta'),
                ],
              ),
            )
          : Text(
              '${item.version} · $trailingMeta',
              style: TextStyle(color: colors.muted, fontSize: 12),
            );

      return SettingsRow(
        title: item.name,
        statusDotColor: item.enabled ? colors.statusReady : colors.muted,
        subtitleWidget: subtitleWidget,
        actions: editing
            ? [
                ConsoleActionButton.prepared(
                  item.enabled ? s.extDisable : s.extEnable,
                  null,
                  () => _prepareChange(
                    item,
                    item.enabled ? 'disable' : 'enable',
                  ),
                ),
                if (item.kind == 'metadata')
                  _MetadataCredentialButton(item, editing: true),
                ConsoleActionButton.prepared(
                  s.remove,
                  null,
                  () => _prepareChange(item, 'remove'),
                  destructive: true,
                ),
              ]
            : [
                if (update != null)
                  ConsoleActionButton.prepared(
                    s.extUpdate,
                    null,
                    () => _prepareInstall(
                      item.repository,
                      update,
                      s.extUpdate,
                      item,
                    ),
                    primary: true,
                  ),
                if (item.kind == 'metadata')
                  _MetadataCredentialButton(item, editing: false),
              ],
      );
    }

    var firstGroup = true;
    Widget group(String label, List<InstalledExtension> items) {
      final isFirst = firstGroup;
      firstGroup = false;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsGroupLabel(label, first: isFirst),
          SettingsCard(
            editing: editing,
            children: [for (final item in items) buildRow(item)],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stores.isNotEmpty) group(s.stores, stores),
        if (metadata.isNotEmpty) group(s.metadata, metadata),
        if (other.isNotEmpty) group(s.extensions, other),
      ],
    );
  }

  Widget _buildBrowse(
    BuildContext context,
    ExtensionCatalog data,
    String? selectedRepo,
  ) {
    final s = context.t;
    final colors = AppColors.of(context);
    final packages = {for (final e in data.extensions) e.id: e};
    final targetRepos = selectedRepo != null
        ? [selectedRepo]
        : data.repositories;

    final entries = <(String url, RepositoryExtension item)>[];
    final errors = <(String url, Object error)>[];
    var anyLoading = false;

    for (final url in targetRepos) {
      final asyncRepo = ref.watch(extensionRepositoryProvider(url));
      if (asyncRepo.isLoading && !asyncRepo.hasValue) {
        anyLoading = true;
      }
      if (asyncRepo.hasError) {
        errors.add((url, asyncRepo.error!));
      }
      final repo = asyncRepo.asData?.value;
      if (repo != null) {
        for (final item in repo.extensions) {
          entries.add((url, item));
        }
      }
    }

    if (entries.isEmpty && errors.isEmpty && anyLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: LinearProgressIndicator(),
      );
    }

    final stores = entries
        .where((entry) => entry.$2.kind == 'store')
        .toList(growable: false);
    final metadata = entries
        .where((entry) => entry.$2.kind != 'store')
        .toList(growable: false);

    Widget buildRow(String url, RepositoryExtension item) {
      final installed = packages[item.id];
      final source = repositoryShortName(url, s);
      final isSameRepo = installed != null && installed.repository == url;
      final hasComparableApprovals =
          isSameRepo &&
          installed.approval.isNotEmpty &&
          item.approval.isNotEmpty;
      final isUpdate =
          hasComparableApprovals && installed.approval != item.approval;
      final isCurrent =
          hasComparableApprovals && installed.approval == item.approval;
      final isOtherSource = installed != null && installed.repository != url;

      final subtitleWidget = isUpdate
          ? Text.rich(
              TextSpan(
                style: TextStyle(color: colors.muted, fontSize: 12),
                children: [
                  TextSpan(
                    text: '${item.version} ${s.extUpdateAvailable}',
                    style: TextStyle(
                      color: colors.statusWarning,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  TextSpan(text: ' · ${installed.version} · $source'),
                ],
              ),
            )
          : Text(
              [
                item.version,
                source,
                if (isCurrent) s.installed,
                if (isOtherSource) s.extDifferentSource,
              ].join(' · '),
              style: TextStyle(color: colors.muted, fontSize: 12),
            );

      return SettingsRow(
        title: item.name,
        subtitleWidget: subtitleWidget,
        actions: [
          if (isCurrent)
            Text(
              s.installed,
              style: TextStyle(color: colors.muted, fontSize: 12),
            )
          else if (isOtherSource)
            Text(
              s.extDifferentSource,
              style: TextStyle(color: colors.muted, fontSize: 12),
            )
          else
            ConsoleActionButton.prepared(
              isUpdate ? s.extUpdate : s.install,
              null,
              () => _prepareInstall(
                url,
                item,
                isUpdate ? s.extUpdate : s.install,
                installed,
              ),
              primary: true,
            ),
        ],
      );
    }

    var firstGroup = true;
    Widget group(
      String label,
      List<(String url, RepositoryExtension item)> items,
    ) {
      final isFirst = firstGroup;
      firstGroup = false;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsGroupLabel(label, first: isFirst),
          SettingsCard(
            children: [
              for (final (url, item) in items) buildRow(url, item),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (url, error) in errors)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SettingsCard(
              children: [
                SettingsRow(
                  title: repositoryShortName(url, s),
                  subtitle: errorReason(error, s),
                  statusDotColor: colors.statusError,
                  actions: [
                    OutlinedButton(
                      onPressed: () =>
                          ref.invalidate(extensionRepositoryProvider(url)),
                      child: Text(s.retry),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (stores.isNotEmpty) group(s.stores, stores),
        if (metadata.isNotEmpty) group(s.metadata, metadata),
        if (stores.isEmpty && metadata.isEmpty && errors.isEmpty)
          SettingsCard(
            children: [SettingsRow(title: s.noExtensionsAvailable)],
          ),
      ],
    );
  }

  Widget _buildRepositories(
    BuildContext context,
    ExtensionCatalog data,
    bool editing,
  ) {
    final s = context.t;
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            s.repositoriesSubtitle,
            style: TextStyle(color: colors.muted, fontSize: 12.5),
          ),
        ),
        SettingsCard(
          editing: editing,
          children: [
            for (final url in data.repositories)
              Builder(
                builder: (context) {
                  final detail = data.detailFor(url);
                  final isBuiltIn = url == 'bundled';
                  final repoData = ref
                      .watch(extensionRepositoryProvider(url))
                      .asData
                      ?.value;
                  final extCount = repoData?.extensions.length;
                  if (isBuiltIn) {
                    return SettingsRow(
                      title: s.repoBuiltIn,
                      subtitle: [
                        s.repoBuiltInSubtitle,
                        if (extCount != null)
                          s.repoExtensionCount(count: extCount),
                      ].join(' · '),
                    );
                  }
                  final sourceText = detail?.source == 'ui'
                      ? s.repoSourceUi
                      : s.repoSourceEnv;
                  final metaLine = [
                    sourceText,
                    if (detail != null && detail.hosts.isNotEmpty)
                      s.repoHostsLine(hosts: detail.hosts.join(', ')),
                    if (extCount != null) s.repoExtensionCount(count: extCount),
                  ].join(' · ');
                  return SettingsRow(
                    title: repositoryShortName(url, s),
                    subtitleWidget: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          url,
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          metaLine,
                          style: TextStyle(color: colors.muted, fontSize: 12),
                        ),
                      ],
                    ),
                    actions: [
                      if (editing && (detail?.removable ?? false))
                        KeyedSubtree(
                          key: ValueKey('repo-detail-$url'),
                          child: ConsoleActionButton.prepared(
                            s.remove,
                            null,
                            () => _prepareRemoveRepository(url),
                            key: const ValueKey('remove-repository-button'),
                            destructive: true,
                          ),
                        ),
                    ],
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _MetadataCredentialButton extends ConsumerWidget {
  const _MetadataCredentialButton(
    this.extension, {
    required this.editing,
  });

  final InstalledExtension extension;
  final bool editing;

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

    if (!isConfigured) {
      if (editing) return const SizedBox.shrink();
      return ConsoleActionButton.prepared(
        metadata ? s.importMetadata : s.extApiKeyButton,
        null,
        () => prepareEdit(clear: false),
      );
    }
    if (!editing) {
      if (!extension.credentialInvalid) return const SizedBox.shrink();
      return ConsoleActionButton.prepared(
        metadata ? s.replaceMetadata : s.extApiKeyButton,
        null,
        () => prepareEdit(clear: false),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        ConsoleActionButton.prepared(
          metadata ? s.replaceMetadata : s.extApiKeyButton,
          null,
          () => prepareEdit(clear: false),
        ),
        ConsoleActionButton.prepared(
          s.disconnect,
          null,
          () => prepareEdit(clear: true),
          destructive: true,
        ),
      ],
    );
  }
}
