import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'account_credential_fields.dart';
import 'extensions_controller.dart';
import 'steam_credential_dialog.dart';
import 'store_auth_dialog.dart';

class CredentialButton extends ConsumerWidget {
  const CredentialButton(
    this.extension, {
    this.account,
    this.existingAccountIds = const [],
    super.key,
  });

  final InstalledExtension extension;
  final StoreAccountEntry? account;
  final Iterable<String> existingAccountIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.extensions;
    if (!extensionCanConfigureCredential(extension)) {
      return const SizedBox.shrink();
    }
    final metadata = extension.isLocalMetadataExport;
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
        return () => ref
            .read(extensionsControllerProvider.notifier)
            .setCredential(extension, '', account: targetAccount);
      }
      if (extension.isBundled && extension.id == 'store-steam') {
        final result = await showSteamCredentialDialog(
          context,
          title: text.connectTitle(id: extension.id),
          description: description,
          existingAccount: account,
          accountId: targetAccount,
          existingAccountIds: existingAccountIds,
        );
        if (result == null) return null;
        return () => ref
            .read(extensionsControllerProvider.notifier)
            .setCredential(
              extension,
              result.credential,
              account: result.accountId,
              label: result.label,
            );
      }
      if (extension.kind == 'store' && !extension.isLocalPurchaseExport) {
        final result = await showStoreAuthDialog(
          context,
          extension: extension,
          title: text.connectTitle(id: extension.id),
          description: description,
          existingAccount: account,
          accountId: targetAccount,
          existingAccountIds: existingAccountIds,
        );
        if (result == null) return null;
        return () => ref
            .read(extensionsControllerProvider.notifier)
            .setCredential(
              extension,
              result.credential,
              account: result.accountId,
              label: result.label,
            );
      }
      final value = await prompt(
        context,
        text.connectTitle(id: extension.id),
        extensionCredentialLabel(extension),
        description: description,
        secret: true,
      );
      if (value == null) return null;
      return () => ref
          .read(extensionsControllerProvider.notifier)
          .setCredential(extension, value, account: targetAccount);
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionButton.prepared(
          metadata
              ? (isConfigured ? text.replaceMetadata : text.importMetadata)
              : purchases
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
