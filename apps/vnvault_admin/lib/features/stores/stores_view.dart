import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/extension_models.dart';
import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_controller.dart';
import 'purchase_mirror_dialog.dart';
import 'store_credential_button.dart';
import 'store_credential_dialog.dart';
import 'stores_controller.dart';
import 'stores_model.dart';

typedef _SelectedAccount = ({String storeId, String accountId});

String? _storeReadinessHint(
  InstalledExtension store, {
  StoreAccountEntry? account,
}) {
  if (!store.isBundled) return null;
  final text = t.stores;
  if (store.id == 'store-steam') {
    if (store.steamDepotAvailable == false) {
      return text.steamDepotUnavailable;
    }
    final configured = account?.configured ?? store.configured;
    final canMirror = account?.canMirror ?? store.canMirror;
    if (configured && canMirror == false) {
      return text.steamUsernameRequired;
    }
  } else if (store.id == 'store-dlsite' &&
      store.dlsiteWorkerAvailable == false) {
    return text.dlsiteWorkerUnavailable;
  }
  return null;
}

String _accountSubtitle(
  InstalledExtension store, {
  StoreAccountEntry? account,
}) {
  final text = t.stores;
  final invalid = account?.credentialInvalid ?? store.credentialInvalid;
  final configured = account?.configured ?? store.configured;
  final hint = account?.accountHint;
  return [
    !store.enabled
        ? text.disabled
        : invalid
        ? text.invalidCredential
        : configured
        ? text.connected
        : text.noCredential,
    if (hint != null && hint.isNotEmpty) hint,
    if (store.enabled && !invalid)
      ?_storeReadinessHint(store, account: account),
  ].join(' · ');
}

class StoreView extends ConsumerStatefulWidget {
  const StoreView({super.key});
  @override
  ConsumerState<StoreView> createState() => _StoreViewState();
}

class _StoreViewState extends ConsumerState<StoreView> {
  final _ownedGamesKey = GlobalKey();
  _SelectedAccount? selected;
  int page = 1;

  void _selectAccount(String storeId, String accountId) {
    final same =
        selected != null &&
        selected!.storeId == storeId &&
        selected!.accountId == accountId;
    setState(() {
      selected = (storeId: storeId, accountId: accountId);
      page = 1;
    });
    if (same) {
      ref.invalidate(storeProvider(storeId, accountId, 1));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _ownedGamesKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _clearSelectionIfMatches(String storeId, String accountId) {
    final current = selected;
    if (current != null &&
        current.storeId == storeId &&
        current.accountId == accountId) {
      setState(() {
        selected = null;
        page = 1;
      });
    }
  }

  Future<void> _sync(String id, String accountId) async {
    await ref
        .read(storesControllerProvider.notifier)
        .syncCatalog(id, account: accountId);
    if (!mounted) return;
    _selectAccount(id, accountId);
    notify(context, t.stores.synced);
  }

  Future<Future<void> Function()?> _prepareAddAccount(
    InstalledExtension store,
  ) {
    if (!extensionCanConfigureCredential(store)) return Future.value();
    return prepareStoreCredentialAction(
      context,
      ref,
      AddStoreAccountTarget(
        store: store,
        title: t.stores.addAccountTitle(store: store.name),
        description: extensionCredentialDescription(store),
        existingAccountIds: store.accounts.map((item) => item.id).toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = t.stores;
    return Fetch(
      ref.watch(extensionsProvider),
      () => ref.invalidate(extensionsProvider),
      (data) {
        final stores = data.extensions.where((e) => e.kind == 'store');
        final current = selected;
        final selectedStore = current == null
            ? null
            : stores.where((s) => s.id == current.storeId).firstOrNull;
        final selectedAccount =
            selectedStore == null ||
                current == null ||
                selectedStore.accounts.isEmpty
            ? null
            : selectedStore.accounts
                  .where((a) => a.id == current.accountId)
                  .firstOrNull;
        final selectionValid =
            selectedStore != null &&
            current != null &&
            selectedStore.enabled &&
            (selectedStore.accounts.isEmpty
                ? (current.accountId == defaultStoreAccountId &&
                      selectedStore.configured &&
                      !selectedStore.credentialInvalid)
                : (selectedAccount != null &&
                      selectedAccount.configured &&
                      !selectedAccount.credentialInvalid));

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Pane(
              text.storeAccounts,
              children: [
                if (stores.isEmpty) Text(text.noStores),
                for (final store in stores)
                  _StoreAccountSection(
                    store: store,
                    selectedAccountId: current?.storeId == store.id
                        ? current?.accountId
                        : null,
                    onAddAccount: () => _prepareAddAccount(store),
                    onSync: (accountId) => _sync(store.id, accountId),
                    onBrowse: (accountId) =>
                        _selectAccount(store.id, accountId),
                    onCredentialChanged: (accountId) =>
                        _clearSelectionIfMatches(store.id, accountId),
                  ),
              ],
            ),
            if (selectionValid)
              _OwnedGamesPane(
                key: _ownedGamesKey,
                store: selectedStore,
                account: selectedAccount,
                accountId: current.accountId,
                page: page,
                onSync: () => _sync(selectedStore.id, current.accountId),
                onPageChanged: (nextPage) => setState(() => page = nextPage),
              ),
          ],
        );
      },
    );
  }
}

class _StoreAccountSection extends StatelessWidget {
  const _StoreAccountSection({
    required this.store,
    required this.selectedAccountId,
    required this.onAddAccount,
    required this.onSync,
    required this.onBrowse,
    required this.onCredentialChanged,
  });

  final InstalledExtension store;
  final String? selectedAccountId;
  final Future<Future<void> Function()?> Function() onAddAccount;
  final Future<void> Function(String accountId) onSync;
  final ValueChanged<String> onBrowse;
  final ValueChanged<String> onCredentialChanged;

  List<Widget> _accountActions({
    StoreAccountEntry? account,
    required String accountId,
    required bool configured,
    required bool invalid,
    Iterable<String> existingAccountIds = const [],
  }) {
    final text = t.stores;
    final active = selectedAccountId == accountId;
    return [
      StoreCredentialButton(
        store,
        account: account,
        existingAccountIds: existingAccountIds,
        onCredentialChanged: onCredentialChanged,
      ),
      if (store.enabled && configured && !invalid) ...[
        ActionButton(text.sync, Icons.sync, () => onSync(accountId)),
        if (active)
          FilledButton.tonal(
            onPressed: () => onBrowse(accountId),
            child: Text(text.browse),
          )
        else
          OutlinedButton(
            onPressed: () => onBrowse(accountId),
            child: Text(text.browse),
          ),
      ],
    ];
  }

  Widget _addAccountButton() => ActionButton.prepared(
    t.stores.addAccount,
    Icons.person_add_outlined,
    onAddAccount,
  );

  @override
  Widget build(BuildContext context) {
    final text = t.stores;
    final canAdd =
        store.enabled &&
        extensionCanConfigureCredential(store) &&
        store.accounts.length < maxStoreAccounts;
    if (store.accounts.isEmpty) {
      return RecordRow(
        store.name,
        icon: Icons.storefront_outlined,
        subtitle: _accountSubtitle(store),
        actions: [
          ..._accountActions(
            accountId: defaultStoreAccountId,
            configured: store.configured,
            invalid: store.credentialInvalid,
          ),
          if (canAdd && store.configured) _addAccountButton(),
        ],
      );
    }
    final existingIds = store.accounts.map((item) => item.id).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RecordRow(
          store.name,
          icon: Icons.storefront_outlined,
          subtitle: !store.enabled ? text.disabled : '${store.accounts.length}',
          actions: [if (canAdd) _addAccountButton()],
        ),
        for (final account in store.accounts)
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: RecordRow(
              account.label.isNotEmpty
                  ? '${account.label} (${account.id})'
                  : account.id == defaultStoreAccountId
                  ? text.defaultAccount
                  : account.id,
              icon: Icons.account_circle_outlined,
              subtitle: _accountSubtitle(store, account: account),
              actions: _accountActions(
                account: account,
                accountId: account.id,
                configured: account.configured,
                invalid: account.credentialInvalid,
                existingAccountIds: existingIds,
              ),
            ),
          ),
      ],
    );
  }
}

class _OwnedGamesPane extends ConsumerWidget {
  const _OwnedGamesPane({
    super.key,
    required this.store,
    required this.account,
    required this.accountId,
    required this.page,
    required this.onSync,
    required this.onPageChanged,
  });

  final InstalledExtension store;
  final StoreAccountEntry? account;
  final String accountId;
  final int page;
  final Future<void> Function() onSync;
  final ValueChanged<int> onPageChanged;

  Future<void> _uploads(
    BuildContext context,
    WidgetRef ref,
    StoreProduct product,
  ) async {
    final result = await ref
        .read(storesControllerProvider.notifier)
        .listUploads(store.id, product.id, account: accountId);
    if (!context.mounted) return;
    final files = result.items;
    final text = t.stores;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(product.title),
          scrollable: true,
          content: SizedBox(
            width: 520,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(files.isEmpty ? text.noUploads : text.uploadHelp),
                for (final file in files) ...[
                  const Divider(),
                  Text(file.title),
                  if (file.size != null)
                    Text(sizeLabel(file.size, unknown: t.common.unknownSize)),
                  SelectableText(text.uploadIdValue(id: file.id)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t.common.close),
            ),
          ],
        ),
      ),
    );
  }

  Future<Future<void> Function()?> _prepareDownload(
    BuildContext context,
    WidgetRef ref,
    StoreProduct product,
    String snapshot,
  ) async {
    final text = t.stores;
    final approved = await confirm(
      context,
      text.downloadGame,
      text.downloadPrompt(title: product.title),
    );
    if (!approved) return null;
    return () async {
      final result = await ref
          .read(storesControllerProvider.notifier)
          .download(
            storeId: store.id,
            account: accountId,
            productId: product.id,
            snapshot: snapshot,
          );
      if (!context.mounted) return;
      notify(context, result.message ?? text.downloadRequested);
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.stores;
    final currentAccount = account;
    final bundled = store.isBundled;
    final catalogOnly = currentAccount != null
        ? store.isAccountCatalogOnly(currentAccount)
        : store.isCatalogOnly;
    final canListUploads =
        currentAccount?.canListUploads ?? store.canListUploads;
    return Pane(
      text.ownedGames,
      subtitle: [
        currentAccount == null || currentAccount.id == defaultStoreAccountId
            ? store.id
            : '${store.id} · ${currentAccount.displayName}',
        if (catalogOnly) text.catalogOnly,
        if (catalogOnly) ?_storeReadinessHint(store, account: currentAccount),
      ].join(' · '),
      children: [
        Fetch(
          ref.watch(storeProvider(store.id, accountId, page)),
          () => ref.invalidate(storeProvider(store.id, accountId, page)),
          (result) {
            final items = result.items;
            final synced = localTime(result.syncedAt);
            final canMirror = bundled && !catalogOnly && items.isNotEmpty;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (synced.isNotEmpty) Text(text.lastSync(time: synced)),
                if (canMirror)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => showDialog<void>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => PurchaseMirrorDialog(
                          storeId: store.id,
                          accountId: accountId,
                          storeName: store.name.isNotEmpty
                              ? store.name
                              : store.id,
                          accountLabel:
                              currentAccount != null &&
                                  currentAccount.id != defaultStoreAccountId
                              ? currentAccount.displayName
                              : null,
                          initialPage: page,
                          snapshot: result.snapshot,
                        ),
                      ),
                      icon: const Icon(Icons.download_for_offline_outlined),
                      label: Text(text.mirror),
                    ),
                  ),
                if (result.syncedAt.isEmpty &&
                    result.snapshot.isEmpty &&
                    items.isEmpty) ...[
                  Text(text.notSyncedYet),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ActionButton(
                      text.sync,
                      Icons.sync,
                      onSync,
                      key: const ValueKey('owned-games-sync'),
                      primary: true,
                    ),
                  ),
                ] else if (items.isEmpty)
                  Text(text.noPurchases),
                for (final product in items)
                  RecordRow(
                    product.title,
                    subtitle: !product.canDownload
                        ? text.idCatalogOnly(id: product.id)
                        : product.id,
                    actions: [
                      if (canListUploads)
                        ActionButton(
                          text.uploads,
                          Icons.folder_open,
                          () => _uploads(context, ref, product),
                        ),
                      if (!catalogOnly && product.canDownload)
                        ActionButton.prepared(
                          text.download,
                          Icons.download_outlined,
                          () => _prepareDownload(
                            context,
                            ref,
                            product,
                            result.snapshot,
                          ),
                        ),
                    ],
                  ),
                PageBar(
                  label: t.common.pageNumber(page: page),
                  onPrevious: page > 1 ? () => onPageChanged(page - 1) : null,
                  onNext: result.more ? () => onPageChanged(page + 1) : null,
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
