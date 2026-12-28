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

/// Admin Settings section for linking and managing multi-account store
/// extensions (Steam QR/credentials, GOG OAuth, JAST 2FA/magic-link, DLsite,
/// itch.io, purchase export JSON, bearer tokens).
class ConnectedStoresSection extends ConsumerWidget {
  const ConnectedStoresSection({super.key});

  Future<Future<void> Function()?> _prepareAddAccount(
    BuildContext context,
    WidgetRef ref,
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
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.t;
    final colors = AppColors.of(context);
    return ConsoleSectionCard(
      title: s.connectedStores,
      children: [
        ConsoleFetch(
          value: ref.watch(extensionCatalogProvider),
          onRetry: () => ref.invalidate(extensionCatalogProvider),
          builder: (data) {
            final stores = data.extensions
                .where((e) => e.kind == 'store')
                .toList(growable: false);
            if (stores.isEmpty) {
              return Text(
                s.noStoresInstalled,
                style: TextStyle(color: colors.muted, fontSize: 13),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final store in stores)
                  _StoreExtensionEntry(
                    store: store,
                    onAddAccount: () => _prepareAddAccount(context, ref, store),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StoreExtensionEntry extends StatelessWidget {
  const _StoreExtensionEntry({
    required this.store,
    required this.onAddAccount,
  });

  final InstalledExtension store;
  final Future<Future<void> Function()?> Function() onAddAccount;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final canAdd =
        store.enabled &&
        extensionCanConfigureCredential(store) &&
        store.accounts.length < maxStoreAccounts;

    Widget addButton() => ConsoleActionButton.prepared(
      s.addAccount,
      Icons.person_add_outlined,
      onAddAccount,
    );

    if (store.accounts.isEmpty) {
      final invalid = store.credentialInvalid;
      final statusColor = !store.enabled
          ? colors.muted
          : invalid
          ? colors.statusError
          : store.configured
          ? colors.statusReady
          : colors.muted;
      return ConsoleRow(
        title: store.name,
        icon: Icons.storefront_outlined,
        iconColor: statusColor,
        badges: [
          if (store.configured && !invalid && store.enabled)
            StatusBadge(s.connected, color: colors.statusReady)
          else if (invalid)
            StatusBadge(s.invalidCredential, color: colors.statusError),
        ],
        subtitle: _accountSubtitle(context, store),
        actions: [
          StoreCredentialButton(store),
          if (canAdd && store.configured) addButton(),
        ],
      );
    }

    final existingIds = store.accounts.map((item) => item.id).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConsoleRow(
          title: store.name,
          icon: Icons.storefront_outlined,
          subtitle: !store.enabled
              ? s.extDisabled
              : '${store.accounts.length} accounts',
          badges: [
            StatusBadge('${store.accounts.length}'),
          ],
          actions: [if (canAdd) addButton()],
        ),
        for (final account in store.accounts)
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: ConsoleRow(
              title: account.label.isNotEmpty
                  ? '${account.label} (${account.id})'
                  : account.id == defaultStoreAccountId
                  ? s.defaultAccount
                  : account.id,
              icon: Icons.account_circle_outlined,
              iconColor: account.credentialInvalid
                  ? colors.statusError
                  : account.configured && store.enabled
                  ? colors.statusReady
                  : colors.muted,
              badges: [
                if (account.configured &&
                    !account.credentialInvalid &&
                    store.enabled)
                  StatusBadge(s.connected, color: colors.statusReady)
                else if (account.credentialInvalid)
                  StatusBadge(s.invalidCredential, color: colors.statusError),
              ],
              subtitle: _accountSubtitle(context, store, account: account),
              actions: [
                StoreCredentialButton(
                  store,
                  account: account,
                  existingAccountIds: existingIds,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
