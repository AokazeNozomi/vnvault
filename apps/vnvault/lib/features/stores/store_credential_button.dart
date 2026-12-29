import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_controller.dart';
import '../extensions/extensions_model.dart';
import 'store_credential_dialog.dart';

class StoreCredentialButton extends ConsumerWidget {
  const StoreCredentialButton(
    this.extension, {
    this.account,
    this.existingAccountIds = const [],
    this.onCredentialChanged,
    this.editing = false,
    super.key,
  });

  final InstalledExtension extension;
  final StoreAccountEntry? account;
  final Iterable<String> existingAccountIds;
  final ValueChanged<String>? onCredentialChanged;
  final bool editing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.t;
    if (!extensionCanConfigureCredential(extension)) {
      return const SizedBox.shrink();
    }
    final purchases = extension.isJsonPurchaseExport;
    final targetAccount = account?.id ?? defaultStoreAccountId;
    final isConfigured = account?.configured ?? extension.configured;
    final invalid = account?.credentialInvalid ?? extension.credentialInvalid;
    final isSecondary =
        account != null && targetAccount != defaultStoreAccountId;
    final description = extensionCredentialDescription(extension, s);

    Future<Future<void> Function()?> prepareEdit({required bool clear}) async {
      if (clear) {
        final approved = await confirmAction(
          context,
          title: isSecondary ? s.removeAccount : s.clearCredential,
          message: isSecondary
              ? s.removeAccountPrompt(
                  account: account!.displayName,
                  id: extension.id,
                  description: description,
                )
              : s.extDisconnectPrompt(
                  id: extension.id,
                  description: description,
                ),
          destructive: true,
        );
        if (!approved) return null;
        return () async {
          await ref
              .read(extensionsControllerProvider.notifier)
              .setCredential(extension, '', account: targetAccount);
          onCredentialChanged?.call(targetAccount);
        };
      }
      return prepareStoreCredentialAction(
        context,
        ref,
        EditStoreAccountTarget(
          store: extension,
          title: s.extConnectTitle(id: extension.id),
          description: description,
          accountId: targetAccount,
          existingAccount: account,
          existingAccountIds: existingAccountIds,
        ),
        onSaved: onCredentialChanged,
      );
    }

    if (!isConfigured) {
      return ConsoleActionButton.prepared(
        purchases ? s.importPurchases : s.connect,
        null,
        () => prepareEdit(clear: false),
      );
    }
    if (!editing) {
      if (!invalid) return const SizedBox.shrink();
      return ConsoleActionButton.prepared(
        purchases ? s.replacePurchases : s.replaceCredential,
        null,
        () => prepareEdit(clear: false),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        ConsoleActionButton.prepared(
          purchases ? s.replacePurchases : s.replaceCredential,
          null,
          () => prepareEdit(clear: false),
        ),
        ConsoleActionButton.prepared(
          isSecondary ? s.removeAccount : s.disconnect,
          null,
          () => prepareEdit(clear: true),
          destructive: true,
        ),
      ],
    );
  }
}
