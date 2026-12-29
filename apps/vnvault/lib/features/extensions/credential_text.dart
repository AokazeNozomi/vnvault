/// Shared credential capability checks and operator-facing copy for extensions.
library;

import '../../i18n/strings.g.dart';
import 'extensions_model.dart';

/// Returns true when the operator can safely review and edit credentials for
/// [extension].
bool extensionCanConfigureCredential(InstalledExtension extension) {
  final host = extension.authHost ?? '';
  final metadata = extension.isJsonMetadataExport;
  final purchases = extension.isJsonPurchaseExport;
  return extension.repository.isNotEmpty &&
      extension.approval.isNotEmpty &&
      extension.revision.isNotEmpty &&
      (purchases || metadata || host.isNotEmpty);
}

/// Short display label for an extension repository (`Built-in` for `'bundled'`,
/// hostname for third-party HTTPS URLs).
String repositoryShortName(String url, [Translations? strings]) {
  final s = strings ?? t;
  if (url == 'bundled') return s.repoBuiltIn;
  final host = Uri.tryParse(url)?.host ?? '';
  return host.isNotEmpty ? host : url;
}

/// Full display label for security/trust confirmation dialogs (`Built-in` for
/// `'bundled'`, full HTTPS URL for third-party repositories).
String repositorySourceLabel(String url, [Translations? strings]) {
  final s = strings ?? t;
  return url == 'bundled' ? s.repoBuiltIn : url;
}

/// Formats the reviewed repository and credential destination summary shown in
/// connect, add-account, and removal dialogs.
String extensionCredentialDescription(
  InstalledExtension extension, [
  Translations? strings,
]) {
  final s = strings ?? t;
  final host = extension.authHost ?? '';
  return [
    s.extRepositoryLine(
      repository: repositorySourceLabel(extension.repository, s),
    ),
    s.extCredentialDestination(host: host.isEmpty ? s.jsonImportOnly : host),
  ].join('\n');
}

/// Official setup instructions and external HTTPS links for a bundled provider.
class CredentialGuideLink {
  const CredentialGuideLink({required this.label, required this.url});

  final String label;
  final String url;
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
String extensionCredentialLabel(
  InstalledExtension extension, [
  Translations? strings,
]) {
  final s = strings ?? t;
  if (extension.isJsonMetadataExport) return s.metadataExport;
  if (extension.isJsonPurchaseExport) return s.purchaseExport;
  return switch (extension.isBundled ? extension.id : null) {
    'metadata-vndb' => s.vndbCredentialLabel,
    'metadata-steamgriddb' => s.steamGridDbCredentialLabel,
    'store-itch' => s.itchGogCredentialLabel,
    _ => s.bearerCredentialLabel,
  };
}

/// Returns setup instructions and official key links for the bundled Steam store.
CredentialGuide steamCredentialGuide([Translations? strings]) {
  final s = strings ?? t;
  return CredentialGuide(
    instructions: s.steamApiKeyHelp,
    links: [
      CredentialGuideLink(
        label: s.steamApiKeyLink,
        url: 'https://steamcommunity.com/dev/apikey',
      ),
      CredentialGuideLink(
        label: s.steamAccountDetailsLink,
        url: 'https://store.steampowered.com/account/',
      ),
    ],
  );
}

/// Returns official credential setup guidance for bundled extensions only.
CredentialGuide? extensionCredentialGuide(
  InstalledExtension extension, [
  Translations? strings,
]) {
  if (!extension.isBundled) return null;
  final s = strings ?? t;
  return switch (extension.id) {
    'metadata-vndb' => CredentialGuide(
      instructions: s.vndbCredentialHelp,
      links: [
        CredentialGuideLink(
          label: s.vndbApiTokensLink,
          url: 'https://vndb.org/u/tokens',
        ),
      ],
    ),
    'metadata-steamgriddb' => CredentialGuide(
      instructions: s.steamGridDbCredentialHelp,
      links: [
        CredentialGuideLink(
          label: s.steamGridDbApiKeyLink,
          url: 'https://www.steamgriddb.com/profile/preferences/api',
        ),
      ],
    ),
    'metadata-erogamescape' => CredentialGuide(
      instructions: s.erogamescapeExportHelp,
      links: [
        CredentialGuideLink(
          label: s.erogamescapeSchemaLink,
          url:
              'https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
        ),
      ],
    ),
    'store-steam' => steamCredentialGuide(s),
    'store-itch' => CredentialGuide(
      instructions: extension.oauthAvailable == true
          ? s.itchOAuthHelp
          : s.itchApiKeyHelp,
      links: [
        CredentialGuideLink(
          label: s.itchApiKeysLink,
          url: 'https://itch.io/user/settings/api-keys',
        ),
      ],
    ),
    _ => null,
  };
}
