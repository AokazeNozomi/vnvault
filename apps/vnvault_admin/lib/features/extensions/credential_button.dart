import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'extensions_controller.dart';
import 'steam_credential_dialog.dart';

class CredentialButton extends ConsumerWidget {
  const CredentialButton(this.extension, {super.key});
  final InstalledExtension extension;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.extensions;
    final host = extension.authHost ?? '';
    final metadata = extension.isLocalMetadataExport;
    final purchases = extension.isLocalPurchaseExport;
    if (extension.repository.isEmpty ||
        extension.approval.isEmpty ||
        extension.revision.isEmpty ||
        (!purchases && !metadata && host.isEmpty)) {
      return const SizedBox.shrink();
    }
    final description = [
      text.repositoryLine(repository: extension.repository),
      text.credentialDestination(
        host: host.isEmpty ? text.localImportOnly : host,
      ),
    ].join('\n');

    Future<Future<void> Function()?> prepareEdit({required bool clear}) async {
      final value = clear
          ? (await confirm(
                  context,
                  text.clearCredential,
                  text.disconnectPrompt(
                    id: extension.id,
                    description: description,
                  ),
                )
                ? ''
                : null)
          : (extension.isBundled && extension.id == 'store-steam')
          ? await showSteamCredentialDialog(
              context,
              title: text.connectTitle(id: extension.id),
              description: description,
            )
          : await prompt(
              context,
              text.connectTitle(id: extension.id),
              metadata
                  ? text.metadataExport
                  : purchases
                  ? text.purchaseExport
                  : switch (extension.isBundled ? extension.id : null) {
                      'metadata-vndb' => text.vndbCredentialLabel,
                      'store-itch' ||
                      'store-gog' => text.itchGogCredentialLabel,
                      _ => text.bearerCredentialLabel,
                    },
              description: description,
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
              ? (extension.configured
                    ? text.replaceMetadata
                    : text.importMetadata)
              : purchases
              ? (extension.configured
                    ? text.replacePurchases
                    : text.importPurchases)
              : extension.configured
              ? text.replaceCredential
              : text.connect,
          Icons.key_outlined,
          () => prepareEdit(clear: false),
        ),
        if (extension.configured)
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
