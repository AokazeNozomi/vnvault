/// Shared credential capability checks and operator-facing copy for extensions.
library;

import '../../core/extension_models.dart';
import '../../core/translations.g.dart';

/// Returns true when the operator can safely review and edit credentials for
/// [extension].
bool extensionCanConfigureCredential(InstalledExtension extension) {
  final host = extension.authHost ?? '';
  final metadata = extension.isLocalMetadataExport;
  final purchases = extension.isLocalPurchaseExport;
  return extension.repository.isNotEmpty &&
      extension.approval.isNotEmpty &&
      extension.revision.isNotEmpty &&
      (purchases || metadata || host.isNotEmpty);
}

/// Formats the reviewed repository and credential destination summary shown in
/// connect, add-account, and removal dialogs.
String extensionCredentialDescription(InstalledExtension extension) {
  final text = t.extensions;
  final host = extension.authHost ?? '';
  return [
    text.repositoryLine(repository: extension.repository),
    text.credentialDestination(
      host: host.isEmpty ? text.localImportOnly : host,
    ),
  ].join('\n');
}

/// Returns the localized input label for [extension]'s credential secret.
String extensionCredentialLabel(InstalledExtension extension) {
  final text = t.extensions;
  if (extension.isLocalMetadataExport) return text.metadataExport;
  if (extension.isLocalPurchaseExport) return text.purchaseExport;
  return switch (extension.isBundled ? extension.id : null) {
    'metadata-vndb' => text.vndbCredentialLabel,
    'store-itch' => text.itchGogCredentialLabel,
    _ => text.bearerCredentialLabel,
  };
}
