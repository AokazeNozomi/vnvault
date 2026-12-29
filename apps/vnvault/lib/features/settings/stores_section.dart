import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_controller.dart';
import '../extensions/extensions_model.dart';
import '../stores/store_credential_button.dart';
import '../stores/store_credential_dialog.dart';
import 'settings_chrome.dart';

String? _storeReadinessHint(
  BuildContext context,
  InstalledExtension store, {
  StoreAccountEntry? account,
}) {
  if (!store.isBundled) return null;
  final s = context.t;
  if (store.id == 'store-steam') {
    if (store.steamDepotAvailable == false) {
      return s.steamDepotUnavailable;
    }
    final configured = account?.configured ?? store.configured;
    final canMirror = account?.canMirror ?? store.canMirror;
    if (configured && canMirror == false) {
      return s.steamUsernameRequired;
    }
  } else if (store.id == 'store-dlsite' &&
      store.dlsiteWorkerAvailable == false) {
    return s.dlsiteWorkerUnavailable;
  }
  return null;
}

String _accountSubtitle(
  BuildContext context,
  InstalledExtension store, {
  StoreAccountEntry? account,
}) {
  final s = context.t;
  final invalid = account?.credentialInvalid ?? store.credentialInvalid;
  final configured = account?.configured ?? store.configured;
  final hint = account?.accountHint;
  return [
    !store.enabled
        ? s.extDisabled
        : invalid
        ? s.invalidCredential
        : configured
        ? s.connected
        : s.noCredential,
    if (hint != null && hint.isNotEmpty) hint,
    if (store.enabled && !invalid)
      ?_storeReadinessHint(context, store, account: account),
  ].join(' · ');
}

/// Tag-free Settings tab for linking and managing multi-account store
/// extensions (Steam QR/credentials, GOG OAuth, JAST 2FA/magic-link, DLsite,
/// itch.io, purchase export JSON, bearer tokens).
class ConnectedStoresSection extends ConsumerStatefulWidget {
  const ConnectedStoresSection({
    this.onBrowseStores,
    this.onOpenUpdates,
    super.key,
  });

  final VoidCallback? onBrowseStores;
  final VoidCallback? onOpenUpdates;

  @override
  ConsumerState<ConnectedStoresSection> createState() =>
      _ConnectedStoresSectionState();
}

class _ConnectedStoresSectionState
    extends ConsumerState<ConnectedStoresSection> {
  bool _editing = false;
  bool _disarmScheduled = false;

  void _disarmIfEmpty() {
    if (!_editing || _disarmScheduled) return;
    _disarmScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disarmScheduled = false;
      if (mounted && _editing) setState(() => _editing = false);
    });
  }

  Future<Future<void> Function()?> _prepareAddAccount(
    BuildContext context,
    InstalledExtension store,
  ) {
    if (!extensionCanConfigureCredential(store)) return Future.value();
    final s = context.t;
    return prepareStoreCredentialAction(
      context,
      ref,
      AddStoreAccountTarget(
        store: store,
        title: s.addAccountTitle(store: store.name),
        description: extensionCredentialDescription(store, s),
        existingAccountIds: store.accounts.map((item) => item.id).toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final updates = ref.watch(extensionUpdatesProvider);

    return ConsoleFetch(
      value: ref.watch(extensionCatalogProvider),
      onRetry: () => ref.invalidate(extensionCatalogProvider),
      builder: (data) {
        final stores = data.extensions
            .where((e) => e.kind == 'store')
            .toList(growable: false);
        final hasConfigured = stores.any(
          (store) =>
              store.configured ||
              store.accounts.any((account) => account.configured),
        );
        if (!hasConfigured && _editing) _disarmIfEmpty();
        final editing = _editing && hasConfigured;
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
                  Text(
                    s.storesTabSubtitle,
                    style: TextStyle(color: colors.muted, fontSize: 12.5),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (hasConfigured)
                        SettingsEditButton(
                          key: const ValueKey('stores-edit-button'),
                          editing: editing,
                          onPressed: () =>
                              setState(() => _editing = !editing),
                        ),
                      if (!editing && widget.onBrowseStores != null)
                        OutlinedButton(
                          onPressed: widget.onBrowseStores,
                          child: Text(s.extBrowseStores),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (stores.isEmpty)
              SettingsCard(
                children: [
                  SettingsRow(
                    title: s.noStoresInstalled,
                    actions: [
                      if (widget.onBrowseStores != null)
                        FilledButton(
                          onPressed: widget.onBrowseStores,
                          child: Text(s.extBrowseStores),
                        ),
                    ],
                  ),
                ],
              )
            else
              SettingsCard(
                editing: editing,
                children: [
                  for (final store in stores)
                    _StoreExtensionEntry(
                      store: store,
                      update: updates[store.id],
                      editing: editing,
                      onOpenUpdates: widget.onOpenUpdates,
                      onAddAccount: () => _prepareAddAccount(context, store),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _StoreExtensionEntry extends StatelessWidget {
  const _StoreExtensionEntry({
    required this.store,
    required this.update,
    required this.editing,
    required this.onAddAccount,
    this.onOpenUpdates,
  });

  final InstalledExtension store;
  final RepositoryExtension? update;
  final bool editing;
  final VoidCallback? onOpenUpdates;
  final Future<Future<void> Function()?> Function() onAddAccount;

  Widget _subtitleWithUpdate(
    BuildContext context,
    String base,
  ) {
    final colors = AppColors.of(context);
    final available = update;
    if (available == null) {
      return Text(
        base,
        style: TextStyle(color: colors.muted, fontSize: 12),
      );
    }
    return Text.rich(
      TextSpan(
        style: TextStyle(color: colors.muted, fontSize: 12),
        children: [
          TextSpan(text: '$base · '),
          TextSpan(
            text: context.t.extVersionAvailable(version: available.version),
            style: TextStyle(
              color: colors.statusWarning,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final canAdd =
        store.enabled &&
        extensionCanConfigureCredential(store) &&
        store.accounts.length < maxStoreAccounts;

    Widget addButton() => ConsoleActionButton.prepared(
      '+ ${s.addAccount}',
      null,
      onAddAccount,
    );

    if (store.accounts.isEmpty) {
      final invalid = store.credentialInvalid;
      final dotColor = !store.enabled
          ? colors.muted
          : invalid
          ? colors.statusError
          : store.configured
          ? colors.statusReady
          : colors.muted;
      return SettingsRow(
        title: store.name,
        statusDotColor: dotColor,
        subtitleWidget: _subtitleWithUpdate(
          context,
          _accountSubtitle(context, store),
        ),
        actions: [
          if (!editing && update != null && onOpenUpdates != null)
            FilledButton(
              onPressed: onOpenUpdates,
              child: Text(s.extUpdate),
            ),
          StoreCredentialButton(store, editing: editing),
          if (!editing && canAdd && store.configured) addButton(),
        ],
      );
    }

    final existingIds = store.accounts.map((item) => item.id).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsRow(
          title: store.name,
          subtitleWidget: _subtitleWithUpdate(
            context,
            !store.enabled
                ? s.extDisabled
                : s.storeAccountCount(count: store.accounts.length),
          ),
          actions: [
            if (!editing && update != null && onOpenUpdates != null)
              FilledButton(
                onPressed: onOpenUpdates,
                child: Text(s.extUpdate),
              ),
            if (!editing && canAdd) addButton(),
          ],
        ),
        for (final account in store.accounts) ...[
          Divider(height: 1, thickness: 1, color: colors.hairline),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: SettingsRow(
              title: account.label.isNotEmpty
                  ? '${account.label} (${account.id})'
                  : account.id == defaultStoreAccountId
                  ? s.defaultAccount
                  : account.id,
              statusDotColor: account.credentialInvalid
                  ? colors.statusError
                  : account.configured && store.enabled
                  ? colors.statusReady
                  : colors.muted,
              subtitle: _accountSubtitle(context, store, account: account),
              actions: [
                StoreCredentialButton(
                  store,
                  account: account,
                  existingAccountIds: existingIds,
                  editing: editing,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
