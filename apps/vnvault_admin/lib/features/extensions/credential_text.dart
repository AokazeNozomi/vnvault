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

/// Official setup instructions and external HTTPS links for a bundled provider.
class CredentialGuideLink {
  const CredentialGuideLink({required this.label, required this.url});

  final String label;
  final String url;

  Uri get uri => Uri.parse(url);
}

class CredentialGuide {
  const CredentialGuide({
    required this.instructions,
    this.links = const [],
  });

  final String instructions;
  final List<CredentialGuideLink> links;
}

/// Returns the localized input label for [extension]'s credential secret.
String extensionCredentialLabel(InstalledExtension extension) {
  final text = t.extensions;
  if (extension.isLocalMetadataExport) return text.metadataExport;
  if (extension.isLocalPurchaseExport) return text.purchaseExport;
  return switch (extension.isBundled ? extension.id : null) {
    'metadata-vndb' => text.vndbCredentialLabel,
    'metadata-steamgriddb' => text.steamGridDbCredentialLabel,
    'store-itch' => text.itchGogCredentialLabel,
    _ => text.bearerCredentialLabel,
  };
}

/// Returns setup instructions and official key links for the bundled Steam store.
CredentialGuide steamCredentialGuide() {
  final text = t.extensions;
  return CredentialGuide(
    instructions: text.steamApiKeyHelp,
    links: [
      CredentialGuideLink(
        label: text.steamApiKeyLink,
        url: 'https://steamcommunity.com/dev/apikey',
      ),
      CredentialGuideLink(
        label: text.steamAccountDetailsLink,
        url: 'https://store.steampowered.com/account/',
      ),
    ],
  );
}

/// Returns official credential setup guidance for bundled extensions only.
CredentialGuide? extensionCredentialGuide(InstalledExtension extension) {
  if (!extension.isBundled) return null;
  final text = t.extensions;
  return switch (extension.id) {
    'metadata-vndb' => CredentialGuide(
      instructions: text.vndbCredentialHelp,
      links: [
        CredentialGuideLink(
          label: text.vndbApiTokensLink,
          url: 'https://vndb.org/u/tokens',
        ),
      ],
    ),
    'metadata-steamgriddb' => CredentialGuide(
      instructions: text.steamGridDbCredentialHelp,
      links: [
        CredentialGuideLink(
          label: text.steamGridDbApiKeyLink,
          url: 'https://www.steamgriddb.com/profile/preferences/api',
        ),
      ],
    ),
    'metadata-erogamescape' => CredentialGuide(
      instructions: text.erogamescapeExportHelp,
      links: [
        CredentialGuideLink(
          label: text.erogamescapeSchemaLink,
          url:
              'https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
        ),
      ],
    ),
    'store-steam' => steamCredentialGuide(),
    'store-itch' => CredentialGuide(
      instructions: extension.oauthAvailable == true
          ? text.itchOAuthHelp
          : text.itchApiKeyHelp,
      links: [
        CredentialGuideLink(
          label: text.itchApiKeysLink,
          url: 'https://itch.io/user/settings/api-keys',
        ),
      ],
    ),
    _ => null,
  };
}
