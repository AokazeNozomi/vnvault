import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/extension_models.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../extensions/credential_text.dart';
import 'store_credential_dialog.dart';
import 'stores_controller.dart';

class StoreCredentialButton extends ConsumerWidget {
  const StoreCredentialButton(
    this.extension, {
    this.account,
    this.existingAccountIds = const [],
    this.onCredentialChanged,
    super.key,
  });

  final InstalledExtension extension;
  final StoreAccountEntry? account;
  final Iterable<String> existingAccountIds;
  final ValueChanged<String>? onCredentialChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.extensions;
    if (!extensionCanConfigureCredential(extension)) {
      return const SizedBox.shrink();
    }
    final purchases = extension.isLocalPurchaseExport;
    final targetAccount = account?.id ?? defaultStoreAccountId;
    final isConfigured = account?.configured ?? extension.configured;
    final isSecondary =
        account != null && targetAccount != defaultStoreAccountId;
    final description = extensionCredentialDescription(extension);

    Future<Future<void> Function()?> prepareEdit({required bool clear}) async {
      if (clear) {
        final approved = await confirm(
          context,
          isSecondary ? text.removeAccount : text.clearCredential,
          isSecondary
              ? text.removeAccountPrompt(
                  account: account!.displayName,
                  id: extension.id,
                  description: description,
                )
              : text.disconnectPrompt(
                  id: extension.id,
                  description: description,
                ),
        );
        if (!approved) return null;
        return () async {
          await ref
              .read(storesControllerProvider.notifier)
              .setStoreCredential(extension, '', account: targetAccount);
          onCredentialChanged?.call(targetAccount);
        };
      }
      final result = await showStoreCredentialDialog(
        context,
        EditStoreAccountTarget(
          store: extension,
          title: text.connectTitle(id: extension.id),
          description: description,
          accountId: targetAccount,
          existingAccount: account,
          existingAccountIds: existingAccountIds,
        ),
      );
      if (result == null) return null;
      return () async {
        await ref
            .read(storesControllerProvider.notifier)
            .setStoreCredential(
              extension,
              result.credential,
              account: result.accountId,
              label: result.label,
            );
        onCredentialChanged?.call(result.accountId);
      };
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionButton.prepared(
          purchases
              ? (isConfigured ? text.replacePurchases : text.importPurchases)
              : isConfigured
              ? text.replaceCredential
              : text.connect,
          Icons.key_outlined,
          () => prepareEdit(clear: false),
        ),
        if (isConfigured)
          ActionButton.prepared(
            isSecondary ? text.removeAccount : text.disconnect,
            Icons.link_off,
            () => prepareEdit(clear: true),
            destructive: true,
          ),
      ],
    );
  }
}
