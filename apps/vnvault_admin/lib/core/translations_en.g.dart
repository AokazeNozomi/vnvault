///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

part of 'translations.g.dart';

// Path: <root>
typedef TranslationsEn = Translations; // ignore: unused_element
class Translations with BaseTranslations<AppLocale, Translations> {
	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	Translations({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.en,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  ) {
		_meta.setFlatMapFunction(_flatMapFunction);
	}

	/// Metadata for the translations of <en>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	/// Access flat map
	dynamic operator[](String key) => _meta.getTranslation(key);

	late final Translations _root = this; // ignore: unused_field

	Translations $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => Translations(meta: meta ?? this.$meta);

	// Translations
	late final Translations$auth$en auth = Translations$auth$en._(_root);
	late final Translations$common$en common = Translations$common$en._(_root);
	late final Translations$extensions$en extensions = Translations$extensions$en._(_root);
	late final Translations$keys$en keys = Translations$keys$en._(_root);
	late final Translations$library$en library = Translations$library$en._(_root);
	late final Translations$overview$en overview = Translations$overview$en._(_root);
	late final Translations$storage$en storage = Translations$storage$en._(_root);
	late final Translations$stores$en stores = Translations$stores$en._(_root);
}

// Path: auth
class Translations$auth$en {
	Translations$auth$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Sign in'
	String get signIn => 'Sign in';

	/// en: 'Signing in…'
	String get signingIn => 'Signing in…';

	/// en: 'Create administrator'
	String get create => 'Create administrator';

	/// en: 'Username'
	String get username => 'Username';

	/// en: 'Password'
	String get password => 'Password';

	/// en: 'Server administration'
	String get heading => 'Server administration';

	/// en: 'This account does not have administrator access.'
	String get denied => 'This account does not have administrator access.';

	/// en: 'Continue with single sign-on'
	String get ssoButton => 'Continue with single sign-on';

	/// en: 'Sign in through the configured proxy, then try again.'
	String get externalHelp => 'Sign in through the configured proxy, then try again.';

	/// en: 'Set up the first administrator with a password of at least 12 characters.'
	String get setupHelp => 'Set up the first administrator with a password of at least 12 characters.';

	/// en: 'Enter a username and password.'
	String get missingCredentials => 'Enter a username and password.';

	/// en: 'Use 1–64 letters, digits, dots, underscores or hyphens for the username and 12–256 characters for the password.'
	String get invalidSetupCredentials => 'Use 1–64 letters, digits, dots, underscores or hyphens for the username and 12–256 characters for the password.';

	/// en: 'Check your username and password.'
	String get invalidCredentials => 'Check your username and password.';
}

// Path: common
class Translations$common$en {
	Translations$common$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'VNVault'
	String get appName => 'VNVault';

	/// en: 'VNVault Admin'
	String get adminTitle => 'VNVault Admin';

	/// en: 'ADMINISTRATION'
	String get administration => 'ADMINISTRATION';

	/// en: 'Overview'
	String get overview => 'Overview';

	/// en: 'Library'
	String get library => 'Library';

	/// en: 'Extensions'
	String get extensions => 'Extensions';

	/// en: 'Stores'
	String get stores => 'Stores';

	/// en: 'Hosts & sessions'
	String get sessions => 'Hosts & sessions';

	/// en: 'Jobs'
	String get jobs => 'Jobs';

	/// en: 'Storage'
	String get storage => 'Storage';

	/// en: 'API keys'
	String get keys => 'API keys';

	/// en: 'Refresh'
	String get refresh => 'Refresh';

	/// en: 'Try again'
	String get retry => 'Try again';

	/// en: 'Close'
	String get close => 'Close';

	/// en: 'Cancel'
	String get cancel => 'Cancel';

	/// en: 'Confirm'
	String get confirm => 'Confirm';

	/// en: 'No results'
	String get empty => 'No results';

	/// en: 'Sign out'
	String get signOut => 'Sign out';

	/// en: 'Unknown'
	String get unknownSize => 'Unknown';

	/// en: 'Previous page'
	String get previousPage => 'Previous page';

	/// en: 'Next page'
	String get nextPage => 'Next page';

	/// en: 'Page $page'
	String pageNumber({required Object page}) => 'Page ${page}';

	/// en: 'A value is required.'
	String get valueRequired => 'A value is required.';

	/// en: 'The server could not complete this request. Check your connection and permissions.'
	String get error => 'The server could not complete this request. Check your connection and permissions.';

	/// en: 'Sign in again to continue.'
	String get expired => 'Sign in again to continue.';

	/// en: 'This account or browser origin does not have access.'
	String get forbidden => 'This account or browser origin does not have access.';

	/// en: 'Too many requests. Wait before retrying.'
	String get tooManyRequests => 'Too many requests. Wait before retrying.';

	/// en: 'Browser access is unavailable. Check the server configuration.'
	String get unavailable => 'Browser access is unavailable. Check the server configuration.';

	/// en: 'Check the entered values and try again.'
	String get badRequest => 'Check the entered values and try again.';

	/// en: 'The extension or its credential changed. Review the current installation before trying again.'
	String get staleExtensionReview => 'The extension or its credential changed. Review the current installation before trying again.';

	/// en: 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.'
	String get downloadSteamSessionRequired => 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.';

	/// en: 'Steam app is unavailable for this account or selected operating system.'
	String get downloadSteamAppUnavailable => 'Steam app is unavailable for this account or selected operating system.';

	/// en: 'Store sign-in expired or was rejected. Reconnect this account in Stores.'
	String get downloadStoreSessionExpired => 'Store sign-in expired or was rejected. Reconnect this account in Stores.';

	/// en: 'Verification code was rejected. Check the code and try again.'
	String get downloadTwoFactorInvalid => 'Verification code was rejected. Check the code and try again.';

	/// en: 'Verification expired or reached the attempt limit. Start sign-in again.'
	String get downloadTwoFactorExpired => 'Verification expired or reached the attempt limit. Start sign-in again.';

	/// en: 'DLsite requested a browser verification challenge. Automatic sign-in is paused until the challenge clears.'
	String get downloadDlsiteChallengeRequired => 'DLsite requested a browser verification challenge. Automatic sign-in is paused until the challenge clears.';

	/// en: 'Blocked by this server's content policy.'
	String get downloadContentDenied => 'Blocked by this server\'s content policy.';

	/// en: 'Download exceeded the configured file or size limit.'
	String get downloadQuotaExceeded => 'Download exceeded the configured file or size limit.';

	/// en: 'Download timed out before completing.'
	String get downloadTimeout => 'Download timed out before completing.';

	/// en: 'Download failed.'
	String get downloadFailed => 'Download failed.';

	/// en: 'Administrator'
	String get administrator => 'Administrator';
}

// Path: extensions
class Translations$extensions$en {
	Translations$extensions$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Installed extensions'
	String get installedExtensions => 'Installed extensions';

	/// en: 'Choose a repository below to install your first extension.'
	String get installFirst => 'Choose a repository below to install your first extension.';

	/// en: 'Enabled'
	String get enabled => 'Enabled';

	/// en: 'Disabled'
	String get disabled => 'Disabled';

	/// en: 'Disable'
	String get disable => 'Disable';

	/// en: 'Enable'
	String get enable => 'Enable';

	/// en: 'Remove'
	String get remove => 'Remove';

	/// en: 'Remove extension'
	String get removeTitle => 'Remove extension';

	/// en: 'Remove $id $version from this server? This also deletes its saved credential and cached purchases. Repository · $repository'
	String removeWarning({required Object id, required Object version, required Object repository}) => 'Remove ${id} ${version} from this server? This also deletes its saved credential and cached purchases.\n\nRepository · ${repository}';

	/// en: 'Repositories'
	String get repositories => 'Repositories';

	/// en: 'Choose a source configured on this server.'
	String get repositoriesSubtitle => 'Choose a source configured on this server.';

	/// en: 'No extensions available.'
	String get noExtensions => 'No extensions available.';

	/// en: 'Install'
	String get install => 'Install';

	/// en: 'Update'
	String get update => 'Update';

	/// en: 'Installed'
	String get installed => 'Installed';

	/// en: 'Different source'
	String get differentSource => 'Different source';

	/// en: '$action extension'
	String installTitle({required Object action}) => '${action} extension';

	/// en: 'Trust $id $version from $url? The server will run this extension.'
	String trustPrompt({required Object id, required Object version, required Object url}) => 'Trust ${id} ${version} from ${url}? The server will run this extension.';

	/// en: 'Network access · $hosts'
	String networkAccess({required Object hosts}) => 'Network access · ${hosts}';

	/// en: 'Credential destination · $host'
	String credentialDestination({required Object host}) => 'Credential destination · ${host}';

	/// en: 'Local import only'
	String get localImportOnly => 'Local import only';

	/// en: 'Repository · $repository'
	String repositoryLine({required Object repository}) => 'Repository · ${repository}';

	/// en: 'SHA-256 $digest'
	String sha256Block({required Object digest}) => 'SHA-256\n${digest}';

	/// en: '$id installed.'
	String installedNotice({required Object id}) => '${id} installed.';

	/// en: 'Missing review information.'
	String get missingReview => 'Missing review information.';

	/// en: 'Clear credential'
	String get clearCredential => 'Clear credential';

	/// en: 'Disconnect $id? $description'
	String disconnectPrompt({required Object id, required Object description}) => 'Disconnect ${id}?\n\n${description}';

	/// en: 'Connect $id'
	String connectTitle({required Object id}) => 'Connect ${id}';

	/// en: 'Metadata export (JSON)'
	String get metadataExport => 'Metadata export (JSON)';

	/// en: 'Purchase export (JSON)'
	String get purchaseExport => 'Purchase export (JSON)';

	/// en: 'Add a Steam login username to enable DepotDownloader transfers. Never enter a Steam password; sign in once on the server with QR.'
	String get steamHelp => 'Add a Steam login username to enable DepotDownloader transfers. Never enter a Steam password; sign in once on the server with QR.';

	/// en: 'Find your 17-digit SteamID64 on Steam Account Details, then register a Steam Web API key (any domain label works).'
	String get steamApiKeyHelp => 'Find your 17-digit SteamID64 on Steam Account Details, then register a Steam Web API key (any domain label works).';

	/// en: 'Get Steam Web API key'
	String get steamApiKeyLink => 'Get Steam Web API key';

	/// en: 'Find SteamID64'
	String get steamAccountDetailsLink => 'Find SteamID64';

	/// en: 'Server session directory · $path'
	String steamSessionPath({required Object path}) => 'Server session directory · ${path}';

	/// en: 'Leave SteamID64 and Web API key blank to keep the saved credentials while updating username, OS, or private App IDs.'
	String get steamKeepCredentialsHelp => 'Leave SteamID64 and Web API key blank to keep the saved credentials while updating username, OS, or private App IDs.';

	/// en: 'Enter both SteamID64 and Web API key, or leave both blank to keep existing values.'
	String get steamCredentialsPairRequired => 'Enter both SteamID64 and Web API key, or leave both blank to keep existing values.';

	/// en: 'SteamID64'
	String get steamIdLabel => 'SteamID64';

	/// en: 'Enter a 17-digit SteamID64.'
	String get steamIdInvalid => 'Enter a 17-digit SteamID64.';

	/// en: 'Steam Web API key'
	String get steamApiKeyLabel => 'Steam Web API key';

	/// en: 'Enter a valid alphanumeric Web API key.'
	String get steamApiKeyInvalid => 'Enter a valid alphanumeric Web API key.';

	/// en: 'Steam login username (optional, for depot downloads)'
	String get steamUsernameLabel => 'Steam login username (optional, for depot downloads)';

	/// en: 'Use letters, numbers, underscores, dots, or hyphens (cannot start with -).'
	String get steamUsernameInvalid => 'Use letters, numbers, underscores, dots, or hyphens (cannot start with -).';

	/// en: 'Private / hidden App IDs (optional, one per line or comma-separated)'
	String get steamPrivateAppIdsLabel => 'Private / hidden App IDs (optional, one per line or comma-separated)';

	/// en: 'Enter up to 100 unique numeric Steam App IDs.'
	String get steamPrivateAppIdsInvalid => 'Enter up to 100 unique numeric Steam App IDs.';

	/// en: 'Depot OS'
	String get steamOsLabel => 'Depot OS';

	/// en: 'Windows (default)'
	String get steamOsWindows => 'Windows (default)';

	/// en: 'Linux'
	String get steamOsLinux => 'Linux';

	/// en: 'macOS'
	String get steamOsMacos => 'macOS';

	/// en: 'Account label'
	String get accountLabelField => 'Account label';

	/// en: 'Account ID'
	String get accountIdField => 'Account ID';

	/// en: 'Use 1–32 lowercase letters, numbers, or hyphens (cannot start with -).'
	String get accountIdInvalid => 'Use 1–32 lowercase letters, numbers, or hyphens (cannot start with -).';

	/// en: 'This account ID is already in use.'
	String get accountIdTaken => 'This account ID is already in use.';

	/// en: 'Enter at most 64 characters without control characters.'
	String get accountLabelInvalid => 'Enter at most 64 characters without control characters.';

	/// en: 'Remove account'
	String get removeAccount => 'Remove account';

	/// en: 'Remove account $account from $id? This deletes its saved credential, cached purchases, and any isolated Steam session directory. $description'
	String removeAccountPrompt({required Object account, required Object id, required Object description}) => 'Remove account ${account} from ${id}? This deletes its saved credential, cached purchases, and any isolated Steam session directory.\n\n${description}';

	/// en: 'VNDB API token'
	String get vndbCredentialLabel => 'VNDB API token';

	/// en: 'Optional — public search, details, and tag dumps work without a token. To authenticate requests, sign in to VNDB, open My Profile → Applications, and create an API token.'
	String get vndbCredentialHelp => 'Optional — public search, details, and tag dumps work without a token. To authenticate requests, sign in to VNDB, open My Profile → Applications, and create an API token.';

	/// en: 'Create VNDB API token'
	String get vndbApiTokensLink => 'Create VNDB API token';

	/// en: 'SteamGridDB API key'
	String get steamGridDbCredentialLabel => 'SteamGridDB API key';

	/// en: 'Sign in to SteamGridDB, open Preferences → API, and generate an API key for cover lookups.'
	String get steamGridDbCredentialHelp => 'Sign in to SteamGridDB, open Preferences → API, and generate an API key for cover lookups.';

	/// en: 'Open SteamGridDB API settings'
	String get steamGridDbApiKeyLink => 'Open SteamGridDB API settings';

	/// en: 'Paste a JSON array of authorized game records (required fields: id and gamename).'
	String get erogamescapeExportHelp => 'Paste a JSON array of authorized game records (required fields: id and gamename).';

	/// en: 'View ErogameScape table fields'
	String get erogamescapeSchemaLink => 'View ErogameScape table fields';

	/// en: 'Create itch.io API key'
	String get itchApiKeysLink => 'Create itch.io API key';

	/// en: 'API key or purchase JSON'
	String get itchGogCredentialLabel => 'API key or purchase JSON';

	/// en: 'Bearer token'
	String get bearerCredentialLabel => 'Bearer token';

	/// en: 'OAuth sign-in'
	String get authMethodOAuth => 'OAuth sign-in';

	/// en: 'Account login'
	String get authMethodLogin => 'Account login';

	/// en: 'API key'
	String get authMethodApiKey => 'API key';

	/// en: 'Purchase JSON'
	String get authMethodPurchaseExport => 'Purchase JSON';

	/// en: 'Start sign-in'
	String get oauthStartButton => 'Start sign-in';

	/// en: 'Preparing sign-in link…'
	String get oauthStarting => 'Preparing sign-in link…';

	/// en: 'Could not start OAuth sign-in. Check server configuration.'
	String get oauthStartFailed => 'Could not start OAuth sign-in. Check server configuration.';

	/// en: 'Open the sign-in URL in your browser, approve access, then paste the authorization code (or full redirect URL) below.'
	String get oauthInstructions => 'Open the sign-in URL in your browser, approve access, then paste the authorization code (or full redirect URL) below.';

	/// en: 'Copy link'
	String get oauthCopyUrl => 'Copy link';

	/// en: 'Open link'
	String get oauthOpenUrl => 'Open link';

	/// en: 'Sign-in URL copied.'
	String get oauthCopied => 'Sign-in URL copied.';

	/// en: 'Authorization code or redirect URL'
	String get oauthCodeLabel => 'Authorization code or redirect URL';

	/// en: 'JAST Store email'
	String get jastEmailLabel => 'JAST Store email';

	/// en: 'DLsite login ID'
	String get dlsiteLoginIdLabel => 'DLsite login ID';

	/// en: 'Password'
	String get storePasswordLabel => 'Password';

	/// en: 'Password (optional — leave blank for email sign-in link)'
	String get jastPasswordOptionalLabel => 'Password (optional — leave blank for email sign-in link)';

	/// en: 'Stored encrypted on the server to automatically refresh your session when it expires.'
	String get storeLoginHelp => 'Stored encrypted on the server to automatically refresh your session when it expires.';

	/// en: 'Signs in with an email sign-in link (pairing number), or enter your email and password if your account uses an authenticator code.'
	String get jastLoginHelp => 'Signs in with an email sign-in link (pairing number), or enter your email and password if your account uses an authenticator code.';

	/// en: 'Verify $store sign-in'
	String twoFactorTitle({required Object store}) => 'Verify ${store} sign-in';

	/// en: 'Enter the verification code sent to your email address.'
	String get twoFactorEmailHelp => 'Enter the verification code sent to your email address.';

	/// en: 'Enter the verification code from your authenticator app or a recovery code.'
	String get twoFactorAppHelp => 'Enter the verification code from your authenticator app or a recovery code.';

	/// en: 'Verification code'
	String get twoFactorCodeLabel => 'Verification code';

	/// en: 'Verify'
	String get twoFactorVerify => 'Verify';

	/// en: 'Approve $store sign-in'
	String magicLinkTitle({required Object store}) => 'Approve ${store} sign-in';

	/// en: 'Open the sign-in link sent to your email and confirm this pairing number:'
	String get magicLinkHelp => 'Open the sign-in link sent to your email and confirm this pairing number:';

	/// en: 'I've approved the link'
	String get magicLinkConfirm => 'I\'ve approved the link';

	/// en: 'Waiting for approval. Open the email link, confirm the pairing number, then try again.'
	String get magicLinkPending => 'Waiting for approval. Open the email link, confirm the pairing number, then try again.';

	/// en: 'Signs in with GOG's official OAuth flow. Only a refresh token is stored; no password is saved.'
	String get gogOAuthHelp => 'Signs in with GOG\'s official OAuth flow. Only a refresh token is stored; no password is saved.';

	/// en: 'Use a permanent API key from Account Settings → Developer → API keys (profile:owned, game:view:uploads), or official OAuth2 PKCE sign-in.'
	String get itchOAuthHelp => 'Use a permanent API key from Account Settings → Developer → API keys (profile:owned, game:view:uploads), or official OAuth2 PKCE sign-in.';

	/// en: 'Create a permanent API key under Account Settings → Developer → API keys (profile:owned, game:view:uploads).'
	String get itchApiKeyHelp => 'Create a permanent API key under Account Settings → Developer → API keys (profile:owned, game:view:uploads).';

	/// en: 'Import metadata'
	String get importMetadata => 'Import metadata';

	/// en: 'Replace metadata'
	String get replaceMetadata => 'Replace metadata';

	/// en: 'Import purchases'
	String get importPurchases => 'Import purchases';

	/// en: 'Replace purchases'
	String get replacePurchases => 'Replace purchases';

	/// en: 'Connect'
	String get connect => 'Connect';

	/// en: 'Replace credential'
	String get replaceCredential => 'Replace credential';

	/// en: 'Disconnect'
	String get disconnect => 'Disconnect';
}

// Path: keys
class Translations$keys$en {
	Translations$keys$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Only enable permissions this device needs. Revoking a key removes its access.'
	String get subtitle => 'Only enable permissions this device needs. Revoking a key removes its access.';

	/// en: 'Create key'
	String get newKey => 'Create key';

	/// en: 'No API keys issued.'
	String get empty => 'No API keys issued.';

	/// en: 'Revoke'
	String get revoke => 'Revoke';

	/// en: 'Revoke key'
	String get revokeTitle => 'Revoke key';

	/// en: 'Revoke access for $name? This cannot be undone.'
	String revokeWarning({required Object name}) => 'Revoke access for ${name}? This cannot be undone.';

	/// en: 'Save your key'
	String get saveKey => 'Save your key';

	/// en: 'Device or integration name'
	String get nameLabel => 'Device or integration name';

	/// en: 'Store this credential securely. It will disappear when you close this window.'
	String get secretHelp => 'Store this credential securely. It will disappear when you close this window.';

	/// en: 'Copy to clipboard'
	String get copy => 'Copy to clipboard';

	/// en: 'Copied'
	String get copied => 'Copied';

	/// en: 'Browse titles'
	String get permRead => 'Browse titles';

	/// en: 'Download files'
	String get permDownload => 'Download files';

	/// en: 'Manage saves'
	String get permSaves => 'Manage saves';

	/// en: 'Control sessions'
	String get permSessions => 'Control sessions';

	/// en: 'Administer server (all user permissions)'
	String get permAdmin => 'Administer server (all user permissions)';

	/// en: 'Run streaming host (exclusive)'
	String get permHost => 'Run streaming host (exclusive)';
}

// Path: library
class Translations$library$en {
	Translations$library$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Indexed games'
	String get indexedGames => 'Indexed games';

	/// en: 'Scan library'
	String get scan => 'Scan library';

	/// en: '$count candidates scanned.'
	String scanned({required Object count}) => '${count} candidates scanned.';

	/// en: 'Import matches'
	String get importMatches => 'Import matches';

	/// en: '$count matches imported.'
	String imported({required Object count}) => '${count} matches imported.';

	/// en: 'Playnite matches (JSON)'
	String get playniteMatchesLabel => 'Playnite matches (JSON)';

	/// en: '[{"folder":"JP/Title","vndbId":"v123"}]'
	String get playniteMatchesHint => '[{"folder":"JP/Title","vndbId":"v123"}]';

	/// en: 'Use a list of objects with folder and vndbId fields.'
	String get invalidMatches => 'Use a list of objects with folder and vndbId fields.';

	/// en: 'Filter this page by title or folder'
	String get filterHint => 'Filter this page by title or folder';

	/// en: 'No games indexed. Scan your library to get started.'
	String get noGames => 'No games indexed. Scan your library to get started.';

	/// en: 'Manage'
	String get manage => 'Manage';

	/// en: 'Page $page · $count shown'
	String pageShown({required Object page, required Object count}) => 'Page ${page} · ${count} shown';

	/// en: 'Edit title'
	String get edit => 'Edit title';

	/// en: 'Title'
	String get titleLabel => 'Title';

	/// en: 'Title updated.'
	String get titleUpdated => 'Title updated.';

	/// en: 'Match VNDB'
	String get vndb => 'Match VNDB';

	/// en: 'VNDB ID'
	String get vndbIdLabel => 'VNDB ID';

	/// en: 'VNDB ID · $id'
	String vndbIdPrefix({required Object id}) => 'VNDB ID · ${id}';

	/// en: 'v123'
	String get vndbHint => 'v123';

	/// en: 'Use v followed by digits.'
	String get invalidVndb => 'Use v followed by digits.';

	/// en: 'VNDB match saved.'
	String get matchSaved => 'VNDB match saved.';

	/// en: 'Unmatched'
	String get unmatched => 'Unmatched';

	/// en: 'Search VNDB'
	String get findVndb => 'Search VNDB';

	/// en: 'Patches'
	String get patch => 'Patches';

	/// en: 'No patches available.'
	String get noPatches => 'No patches available.';

	/// en: 'Compose'
	String get compose => 'Compose';

	/// en: 'Compose build'
	String get composeBuild => 'Compose build';

	/// en: 'Apply $patch to a new build of $title?'
	String composePrompt({required Object patch, required Object title}) => 'Apply ${patch} to a new build of ${title}?';

	/// en: 'Build composed.'
	String get buildComposed => 'Build composed.';

	/// en: 'Choose SteamGridDB cover'
	String get chooseCover => 'Choose SteamGridDB cover';

	/// en: 'Review cover'
	String get reviewCover => 'Review cover';

	/// en: 'Refresh cover'
	String get refreshCover => 'Refresh cover';

	/// en: 'Remove cover'
	String get removeCover => 'Remove cover';

	/// en: 'Remove this selection and return to the provider’s cover?'
	String get removeCoverPrompt => 'Remove this selection and return to the provider’s cover?';

	/// en: 'Check the preview and rate both categories before saving. The server keeps this exact image.'
	String get reviewRatings => 'Check the preview and rate both categories before saving. The server keeps this exact image.';

	/// en: 'Sexual content'
	String get sexualRating => 'Sexual content';

	/// en: 'Violence'
	String get violenceRating => 'Violence';

	/// en: 'Save cover'
	String get saveCover => 'Save cover';

	/// en: 'Cover updated.'
	String get coverChanged => 'Cover updated.';

	/// en: 'This preview is unavailable or has changed. Try another image or refresh.'
	String get coverUnavailable => 'This preview is unavailable or has changed. Try another image or refresh.';

	/// en: 'Refresh the preview or close and reload this title if another administrator updated the cover.'
	String get coverConflictHint => 'Refresh the preview or close and reload this title if another administrator updated the cover.';

	/// en: 'Image $current of $total'
	String coverPosition({required Object current, required Object total}) => 'Image ${current} of ${total}';

	/// en: 'Look up'
	String get lookup => 'Look up';

	/// en: 'Use this match'
	String get chooseMatch => 'Use this match';

	/// en: 'Search'
	String get search => 'Search';

	/// en: 'Search by title'
	String get searchTitle => 'Search by title';

	/// en: 'DLsite product ID'
	String get dlsiteId => 'DLsite product ID';

	/// en: 'This provider has no matching record.'
	String get missingRecord => 'This provider has no matching record.';

	/// en: 'Details'
	String get details => 'Details';

	/// en: 'Artwork results · $count'
	String artworkCount({required Object count}) => 'Artwork results · ${count}';

	/// en: 'original'
	String get metaOriginal => 'original';

	/// en: 'released'
	String get metaReleased => 'released';

	/// en: 'rating'
	String get metaRating => 'rating';

	/// en: 'votes'
	String get metaVotes => 'votes';
}

// Path: overview
class Translations$overview$en {
	Translations$overview$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Sessions'
	String get sessionsCard => 'Sessions';

	/// en: '$total capacity · $free free'
	String capacity({required Object total, required Object free}) => '${total} capacity · ${free} free';

	/// en: 'Streaming hosts'
	String get streamingHosts => 'Streaming hosts';

	/// en: 'Provisioned through the server configuration.'
	String get streamingHostsSubtitle => 'Provisioned through the server configuration.';

	/// en: 'No hosts registered.'
	String get noHosts => 'No hosts registered.';

	/// en: 'No open sessions.'
	String get noSessions => 'No open sessions.';

	/// en: 'Stop'
	String get stop => 'Stop';

	/// en: 'Detach'
	String get detach => 'Detach';

	/// en: 'Stop session'
	String get stopSession => 'Stop session';

	/// en: 'Detach controller'
	String get detachController => 'Detach controller';

	/// en: 'The game will close. Unsaved progress may be lost.'
	String get stopWarning => 'The game will close. Unsaved progress may be lost.';

	/// en: 'The controller will lose access.'
	String get detachWarning => 'The controller will lose access.';

	/// en: 'Session updated.'
	String get sessionUpdated => 'Session updated.';

	/// en: 'Recent jobs'
	String get recentJobs => 'Recent jobs';

	/// en: 'Refreshes every 15 seconds.'
	String get recentJobsSubtitle => 'Refreshes every 15 seconds.';

	/// en: 'Job history'
	String get jobHistory => 'Job history';

	/// en: 'Recent work in this server process. Refreshes every 15 seconds. Queued downloads continue after the browser closes.'
	String get jobHelp => 'Recent work in this server process. Refreshes every 15 seconds. Queued downloads continue after the browser closes.';

	/// en: 'No jobs recorded.'
	String get jobEmpty => 'No jobs recorded.';

	/// en: 'Cancel download'
	String get jobCancel => 'Cancel download';

	/// en: 'Retry download'
	String get jobRetry => 'Retry download';

	/// en: 'Stop this transfer? A file that finished verification may already be in the inbox.'
	String get cancelWarning => 'Stop this transfer? A file that finished verification may already be in the inbox.';

	/// en: 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.'
	String get retryWarning => 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.';

	/// en: 'SHA-256 $hash'
	String sha256Prefix({required Object hash}) => 'SHA-256 ${hash}';
}

// Path: storage
class Translations$storage$en {
	Translations$storage$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Store inbox'
	String get inbox => 'Store inbox';

	/// en: 'Configure STORE_INBOX on the server to stage purchases.'
	String get inboxUnavailable => 'Configure STORE_INBOX on the server to stage purchases.';

	/// en: 'There are no staged downloads on this page.'
	String get inboxEmpty => 'There are no staged downloads on this page.';

	/// en: 'Only completed store downloads appear here. Promoting unpacks a copy into the library and leaves the staged archive in the inbox.'
	String get inboxHelp => 'Only completed store downloads appear here. Promoting unpacks a copy into the library and leaves the staged archive in the inbox.';

	/// en: 'Files · $count · $size staged · $free free'
	String inboxSummary({required Object count, required Object size, required Object free}) => 'Files · ${count} · ${size} staged · ${free} free';

	/// en: 'Verify checksum'
	String get verify => 'Verify checksum';

	/// en: 'The file matches its original SHA-256 checksum.'
	String get verified => 'The file matches its original SHA-256 checksum.';

	/// en: 'The checksum changed. Keep this file out of the library.'
	String get damaged => 'The checksum changed. Keep this file out of the library.';

	/// en: 'Delete staged file'
	String get removeStaged => 'Delete staged file';

	/// en: 'Permanently delete this $size download from the server inbox? The library will stay unchanged.'
	String removeWarning({required Object size}) => 'Permanently delete this ${size} download from the server inbox? The library will stay unchanged.';

	/// en: 'Staged file deleted.'
	String get removed => 'Staged file deleted.';

	/// en: 'Deletion failed.'
	String get deletionFailed => 'Deletion failed.';

	/// en: 'Promote to library'
	String get promoteGame => 'Promote to library';

	/// en: 'Promote as patch'
	String get promotePatch => 'Promote as patch';

	/// en: 'Verify the SHA-256 checksum, unpack safely, and place the files in managed/$target. Existing folders are never overwritten.'
	String promoteGameHelp({required Object target}) => 'Verify the SHA-256 checksum, unpack safely, and place the files in managed/${target}. Existing folders are never overwritten.';

	/// en: 'Verify the SHA-256 checksum, unpack safely, and place the files as a patch folder for the chosen library entry ID.'
	String get promotePatchHelp => 'Verify the SHA-256 checksum, unpack safely, and place the files as a patch folder for the chosen library entry ID.';

	/// en: 'Target folder name'
	String get targetFolder => 'Target folder name';

	/// en: 'Library entry ID'
	String get entryId => 'Library entry ID';

	/// en: 'Enter a simple folder name without slashes or reserved characters.'
	String get invalidTargetName => 'Enter a simple folder name without slashes or reserved characters.';

	/// en: 'Enter a positive numeric library entry ID.'
	String get invalidEntryId => 'Enter a positive numeric library entry ID.';

	/// en: 'Staged file promoted into the library.'
	String get promoted => 'Staged file promoted into the library.';
}

// Path: stores
class Translations$stores$en {
	Translations$stores$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Store accounts'
	String get storeAccounts => 'Store accounts';

	/// en: 'Install a store extension to connect an account.'
	String get noStores => 'Install a store extension to connect an account.';

	/// en: 'Disabled'
	String get disabled => 'Disabled';

	/// en: 'Check the credential and approved download hosts.'
	String get invalidCredential => 'Check the credential and approved download hosts.';

	/// en: 'Connected'
	String get connected => 'Connected';

	/// en: 'No credential saved'
	String get noCredential => 'No credential saved';

	/// en: 'Add account'
	String get addAccount => 'Add account';

	/// en: 'Add $store account'
	String addAccountTitle({required Object store}) => 'Add ${store} account';

	/// en: 'Default'
	String get defaultAccount => 'Default';

	/// en: 'Sync'
	String get sync => 'Sync';

	/// en: 'Store synchronized.'
	String get synced => 'Store synchronized.';

	/// en: 'Browse'
	String get browse => 'Browse';

	/// en: 'Owned games'
	String get ownedGames => 'Owned games';

	/// en: 'Last sync · $time'
	String lastSync({required Object time}) => 'Last sync · ${time}';

	/// en: 'No purchases on this page. Sync to refresh the catalog.'
	String get noPurchases => 'No purchases on this page. Sync to refresh the catalog.';

	/// en: 'Catalog has not been synced yet. Sync to load your owned games.'
	String get notSyncedYet => 'Catalog has not been synced yet. Sync to load your owned games.';

	/// en: 'Catalog only'
	String get catalogOnly => 'Catalog only';

	/// en: '$id · Catalog only'
	String idCatalogOnly({required Object id}) => '${id} · Catalog only';

	/// en: 'Server DepotDownloader is not configured'
	String get steamDepotUnavailable => 'Server DepotDownloader is not configured';

	/// en: 'Add a Steam username to enable depot downloads'
	String get steamUsernameRequired => 'Add a Steam username to enable depot downloads';

	/// en: 'Server DLsite worker is not configured'
	String get dlsiteWorkerUnavailable => 'Server DLsite worker is not configured';

	/// en: 'View uploads'
	String get uploads => 'View uploads';

	/// en: 'Upload ID · $id'
	String uploadIdValue({required Object id}) => 'Upload ID · ${id}';

	/// en: 'No uploads are available for this purchase.'
	String get noUploads => 'No uploads are available for this purchase.';

	/// en: 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.'
	String get uploadHelp => 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.';

	/// en: 'Download'
	String get download => 'Download';

	/// en: 'Download game'
	String get downloadGame => 'Download game';

	/// en: 'Download $title to the server?'
	String downloadPrompt({required Object title}) => 'Download ${title} to the server?';

	/// en: 'Download requested.'
	String get downloadRequested => 'Download requested.';

	/// en: 'Mirror purchases'
	String get mirror => 'Mirror purchases';

	/// en: 'Select this page'
	String get selectPage => 'Select this page';

	/// en: 'Selected · $count'
	String selected({required Object count}) => 'Selected · ${count}';

	/// en: 'Review selection'
	String get review => 'Review selection';

	/// en: 'Change selection'
	String get changeSelection => 'Change selection';

	/// en: 'Download these files from $store to the server inbox, one at a time?'
	String stagingNotice({required Object store}) => 'Download these files from ${store} to the server inbox, one at a time?';

	/// en: 'Download selected'
	String get startMirror => 'Download selected';

	/// en: 'Stop after this file'
	String get stopAfter => 'Stop after this file';

	/// en: 'Stopping after this file'
	String get stopping => 'Stopping after this file';

	/// en: 'Downloading $current of $total'
	String mirrorProgress({required Object current, required Object total}) => 'Downloading ${current} of ${total}';

	/// en: 'Staged in the server inbox · $count'
	String stagedCount({required Object count}) => 'Staged in the server inbox · ${count}';

	/// en: 'Download unconfirmed for $title. Check Jobs and the server inbox before retrying. No more downloads were started.'
	String mirrorFailed({required Object title}) => 'Download unconfirmed for ${title}. Check Jobs and the server inbox before retrying. No more downloads were started.';

	/// en: 'Stopped. Remaining files were skipped.'
	String get mirrorStopped => 'Stopped. Remaining files were skipped.';

	/// en: 'Review remaining files'
	String get reviewRemaining => 'Review remaining files';

	/// en: 'Staged'
	String get staged => 'Staged';

	/// en: 'Unconfirmed'
	String get unconfirmed => 'Unconfirmed';

	/// en: 'Skipped'
	String get skipped => 'Skipped';

	/// en: 'This catalog changed. Close this window and refresh your purchases.'
	String get catalogChanged => 'This catalog changed. Close this window and refresh your purchases.';

	/// en: 'Queue on server'
	String get queue => 'Queue on server';

	/// en: 'Choose Download selected to keep this window open and stop on failure. Queue on server continues in Jobs while you are away and tries each file once.'
	String get queueHelp => 'Choose Download selected to keep this window open and stop on failure. Queue on server continues in Jobs while you are away and tries each file once.';

	/// en: 'Select up to 100 files to queue on the server.'
	String get queueLimit => 'Select up to 100 files to queue on the server.';

	/// en: 'Queued $count downloads. Monitor progress in Jobs.'
	String queued({required Object count}) => 'Queued ${count} downloads. Monitor progress in Jobs.';

	/// en: 'The server could not confirm the queue. Check Jobs before trying again.'
	String get unknownQueue => 'The server could not confirm the queue. Check Jobs before trying again.';
}

/// The flat map containing all translations for locale <en>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on Translations {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'auth.signIn' => 'Sign in',
			'auth.signingIn' => 'Signing in…',
			'auth.create' => 'Create administrator',
			'auth.username' => 'Username',
			'auth.password' => 'Password',
			'auth.heading' => 'Server administration',
			'auth.denied' => 'This account does not have administrator access.',
			'auth.ssoButton' => 'Continue with single sign-on',
			'auth.externalHelp' => 'Sign in through the configured proxy, then try again.',
			'auth.setupHelp' => 'Set up the first administrator with a password of at least 12 characters.',
			'auth.missingCredentials' => 'Enter a username and password.',
			'auth.invalidSetupCredentials' => 'Use 1–64 letters, digits, dots, underscores or hyphens for the username and 12–256 characters for the password.',
			'auth.invalidCredentials' => 'Check your username and password.',
			'common.appName' => 'VNVault',
			'common.adminTitle' => 'VNVault Admin',
			'common.administration' => 'ADMINISTRATION',
			'common.overview' => 'Overview',
			'common.library' => 'Library',
			'common.extensions' => 'Extensions',
			'common.stores' => 'Stores',
			'common.sessions' => 'Hosts & sessions',
			'common.jobs' => 'Jobs',
			'common.storage' => 'Storage',
			'common.keys' => 'API keys',
			'common.refresh' => 'Refresh',
			'common.retry' => 'Try again',
			'common.close' => 'Close',
			'common.cancel' => 'Cancel',
			'common.confirm' => 'Confirm',
			'common.empty' => 'No results',
			'common.signOut' => 'Sign out',
			'common.unknownSize' => 'Unknown',
			'common.previousPage' => 'Previous page',
			'common.nextPage' => 'Next page',
			'common.pageNumber' => ({required Object page}) => 'Page ${page}',
			'common.valueRequired' => 'A value is required.',
			'common.error' => 'The server could not complete this request. Check your connection and permissions.',
			'common.expired' => 'Sign in again to continue.',
			'common.forbidden' => 'This account or browser origin does not have access.',
			'common.tooManyRequests' => 'Too many requests. Wait before retrying.',
			'common.unavailable' => 'Browser access is unavailable. Check the server configuration.',
			'common.badRequest' => 'Check the entered values and try again.',
			'common.staleExtensionReview' => 'The extension or its credential changed. Review the current installation before trying again.',
			'common.downloadSteamSessionRequired' => 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.',
			'common.downloadSteamAppUnavailable' => 'Steam app is unavailable for this account or selected operating system.',
			'common.downloadStoreSessionExpired' => 'Store sign-in expired or was rejected. Reconnect this account in Stores.',
			'common.downloadTwoFactorInvalid' => 'Verification code was rejected. Check the code and try again.',
			'common.downloadTwoFactorExpired' => 'Verification expired or reached the attempt limit. Start sign-in again.',
			'common.downloadDlsiteChallengeRequired' => 'DLsite requested a browser verification challenge. Automatic sign-in is paused until the challenge clears.',
			'common.downloadContentDenied' => 'Blocked by this server\'s content policy.',
			'common.downloadQuotaExceeded' => 'Download exceeded the configured file or size limit.',
			'common.downloadTimeout' => 'Download timed out before completing.',
			'common.downloadFailed' => 'Download failed.',
			'common.administrator' => 'Administrator',
			'extensions.installedExtensions' => 'Installed extensions',
			'extensions.installFirst' => 'Choose a repository below to install your first extension.',
			'extensions.enabled' => 'Enabled',
			'extensions.disabled' => 'Disabled',
			'extensions.disable' => 'Disable',
			'extensions.enable' => 'Enable',
			'extensions.remove' => 'Remove',
			'extensions.removeTitle' => 'Remove extension',
			'extensions.removeWarning' => ({required Object id, required Object version, required Object repository}) => 'Remove ${id} ${version} from this server? This also deletes its saved credential and cached purchases.\n\nRepository · ${repository}',
			'extensions.repositories' => 'Repositories',
			'extensions.repositoriesSubtitle' => 'Choose a source configured on this server.',
			'extensions.noExtensions' => 'No extensions available.',
			'extensions.install' => 'Install',
			'extensions.update' => 'Update',
			'extensions.installed' => 'Installed',
			'extensions.differentSource' => 'Different source',
			'extensions.installTitle' => ({required Object action}) => '${action} extension',
			'extensions.trustPrompt' => ({required Object id, required Object version, required Object url}) => 'Trust ${id} ${version} from ${url}? The server will run this extension.',
			'extensions.networkAccess' => ({required Object hosts}) => 'Network access · ${hosts}',
			'extensions.credentialDestination' => ({required Object host}) => 'Credential destination · ${host}',
			'extensions.localImportOnly' => 'Local import only',
			'extensions.repositoryLine' => ({required Object repository}) => 'Repository · ${repository}',
			'extensions.sha256Block' => ({required Object digest}) => 'SHA-256\n${digest}',
			'extensions.installedNotice' => ({required Object id}) => '${id} installed.',
			'extensions.missingReview' => 'Missing review information.',
			'extensions.clearCredential' => 'Clear credential',
			'extensions.disconnectPrompt' => ({required Object id, required Object description}) => 'Disconnect ${id}?\n\n${description}',
			'extensions.connectTitle' => ({required Object id}) => 'Connect ${id}',
			'extensions.metadataExport' => 'Metadata export (JSON)',
			'extensions.purchaseExport' => 'Purchase export (JSON)',
			'extensions.steamHelp' => 'Add a Steam login username to enable DepotDownloader transfers. Never enter a Steam password; sign in once on the server with QR.',
			'extensions.steamApiKeyHelp' => 'Find your 17-digit SteamID64 on Steam Account Details, then register a Steam Web API key (any domain label works).',
			'extensions.steamApiKeyLink' => 'Get Steam Web API key',
			'extensions.steamAccountDetailsLink' => 'Find SteamID64',
			'extensions.steamSessionPath' => ({required Object path}) => 'Server session directory · ${path}',
			'extensions.steamKeepCredentialsHelp' => 'Leave SteamID64 and Web API key blank to keep the saved credentials while updating username, OS, or private App IDs.',
			'extensions.steamCredentialsPairRequired' => 'Enter both SteamID64 and Web API key, or leave both blank to keep existing values.',
			'extensions.steamIdLabel' => 'SteamID64',
			'extensions.steamIdInvalid' => 'Enter a 17-digit SteamID64.',
			'extensions.steamApiKeyLabel' => 'Steam Web API key',
			'extensions.steamApiKeyInvalid' => 'Enter a valid alphanumeric Web API key.',
			'extensions.steamUsernameLabel' => 'Steam login username (optional, for depot downloads)',
			'extensions.steamUsernameInvalid' => 'Use letters, numbers, underscores, dots, or hyphens (cannot start with -).',
			'extensions.steamPrivateAppIdsLabel' => 'Private / hidden App IDs (optional, one per line or comma-separated)',
			'extensions.steamPrivateAppIdsInvalid' => 'Enter up to 100 unique numeric Steam App IDs.',
			'extensions.steamOsLabel' => 'Depot OS',
			'extensions.steamOsWindows' => 'Windows (default)',
			'extensions.steamOsLinux' => 'Linux',
			'extensions.steamOsMacos' => 'macOS',
			'extensions.accountLabelField' => 'Account label',
			'extensions.accountIdField' => 'Account ID',
			'extensions.accountIdInvalid' => 'Use 1–32 lowercase letters, numbers, or hyphens (cannot start with -).',
			'extensions.accountIdTaken' => 'This account ID is already in use.',
			'extensions.accountLabelInvalid' => 'Enter at most 64 characters without control characters.',
			'extensions.removeAccount' => 'Remove account',
			'extensions.removeAccountPrompt' => ({required Object account, required Object id, required Object description}) => 'Remove account ${account} from ${id}? This deletes its saved credential, cached purchases, and any isolated Steam session directory.\n\n${description}',
			'extensions.vndbCredentialLabel' => 'VNDB API token',
			'extensions.vndbCredentialHelp' => 'Optional — public search, details, and tag dumps work without a token. To authenticate requests, sign in to VNDB, open My Profile → Applications, and create an API token.',
			'extensions.vndbApiTokensLink' => 'Create VNDB API token',
			'extensions.steamGridDbCredentialLabel' => 'SteamGridDB API key',
			'extensions.steamGridDbCredentialHelp' => 'Sign in to SteamGridDB, open Preferences → API, and generate an API key for cover lookups.',
			'extensions.steamGridDbApiKeyLink' => 'Open SteamGridDB API settings',
			'extensions.erogamescapeExportHelp' => 'Paste a JSON array of authorized game records (required fields: id and gamename).',
			'extensions.erogamescapeSchemaLink' => 'View ErogameScape table fields',
			'extensions.itchApiKeysLink' => 'Create itch.io API key',
			'extensions.itchGogCredentialLabel' => 'API key or purchase JSON',
			'extensions.bearerCredentialLabel' => 'Bearer token',
			'extensions.authMethodOAuth' => 'OAuth sign-in',
			'extensions.authMethodLogin' => 'Account login',
			'extensions.authMethodApiKey' => 'API key',
			'extensions.authMethodPurchaseExport' => 'Purchase JSON',
			'extensions.oauthStartButton' => 'Start sign-in',
			'extensions.oauthStarting' => 'Preparing sign-in link…',
			'extensions.oauthStartFailed' => 'Could not start OAuth sign-in. Check server configuration.',
			'extensions.oauthInstructions' => 'Open the sign-in URL in your browser, approve access, then paste the authorization code (or full redirect URL) below.',
			'extensions.oauthCopyUrl' => 'Copy link',
			'extensions.oauthOpenUrl' => 'Open link',
			'extensions.oauthCopied' => 'Sign-in URL copied.',
			'extensions.oauthCodeLabel' => 'Authorization code or redirect URL',
			'extensions.jastEmailLabel' => 'JAST Store email',
			'extensions.dlsiteLoginIdLabel' => 'DLsite login ID',
			'extensions.storePasswordLabel' => 'Password',
			'extensions.jastPasswordOptionalLabel' => 'Password (optional — leave blank for email sign-in link)',
			'extensions.storeLoginHelp' => 'Stored encrypted on the server to automatically refresh your session when it expires.',
			'extensions.jastLoginHelp' => 'Signs in with an email sign-in link (pairing number), or enter your email and password if your account uses an authenticator code.',
			'extensions.twoFactorTitle' => ({required Object store}) => 'Verify ${store} sign-in',
			'extensions.twoFactorEmailHelp' => 'Enter the verification code sent to your email address.',
			'extensions.twoFactorAppHelp' => 'Enter the verification code from your authenticator app or a recovery code.',
			'extensions.twoFactorCodeLabel' => 'Verification code',
			'extensions.twoFactorVerify' => 'Verify',
			'extensions.magicLinkTitle' => ({required Object store}) => 'Approve ${store} sign-in',
			'extensions.magicLinkHelp' => 'Open the sign-in link sent to your email and confirm this pairing number:',
			'extensions.magicLinkConfirm' => 'I\'ve approved the link',
			'extensions.magicLinkPending' => 'Waiting for approval. Open the email link, confirm the pairing number, then try again.',
			'extensions.gogOAuthHelp' => 'Signs in with GOG\'s official OAuth flow. Only a refresh token is stored; no password is saved.',
			'extensions.itchOAuthHelp' => 'Use a permanent API key from Account Settings → Developer → API keys (profile:owned, game:view:uploads), or official OAuth2 PKCE sign-in.',
			'extensions.itchApiKeyHelp' => 'Create a permanent API key under Account Settings → Developer → API keys (profile:owned, game:view:uploads).',
			'extensions.importMetadata' => 'Import metadata',
			'extensions.replaceMetadata' => 'Replace metadata',
			'extensions.importPurchases' => 'Import purchases',
			'extensions.replacePurchases' => 'Replace purchases',
			'extensions.connect' => 'Connect',
			'extensions.replaceCredential' => 'Replace credential',
			'extensions.disconnect' => 'Disconnect',
			'keys.subtitle' => 'Only enable permissions this device needs. Revoking a key removes its access.',
			'keys.newKey' => 'Create key',
			'keys.empty' => 'No API keys issued.',
			'keys.revoke' => 'Revoke',
			'keys.revokeTitle' => 'Revoke key',
			'keys.revokeWarning' => ({required Object name}) => 'Revoke access for ${name}? This cannot be undone.',
			'keys.saveKey' => 'Save your key',
			'keys.nameLabel' => 'Device or integration name',
			'keys.secretHelp' => 'Store this credential securely. It will disappear when you close this window.',
			'keys.copy' => 'Copy to clipboard',
			'keys.copied' => 'Copied',
			'keys.permRead' => 'Browse titles',
			'keys.permDownload' => 'Download files',
			'keys.permSaves' => 'Manage saves',
			'keys.permSessions' => 'Control sessions',
			'keys.permAdmin' => 'Administer server (all user permissions)',
			'keys.permHost' => 'Run streaming host (exclusive)',
			'library.indexedGames' => 'Indexed games',
			'library.scan' => 'Scan library',
			'library.scanned' => ({required Object count}) => '${count} candidates scanned.',
			'library.importMatches' => 'Import matches',
			'library.imported' => ({required Object count}) => '${count} matches imported.',
			'library.playniteMatchesLabel' => 'Playnite matches (JSON)',
			'library.playniteMatchesHint' => '[{"folder":"JP/Title","vndbId":"v123"}]',
			'library.invalidMatches' => 'Use a list of objects with folder and vndbId fields.',
			'library.filterHint' => 'Filter this page by title or folder',
			'library.noGames' => 'No games indexed. Scan your library to get started.',
			'library.manage' => 'Manage',
			'library.pageShown' => ({required Object page, required Object count}) => 'Page ${page} · ${count} shown',
			'library.edit' => 'Edit title',
			'library.titleLabel' => 'Title',
			'library.titleUpdated' => 'Title updated.',
			'library.vndb' => 'Match VNDB',
			'library.vndbIdLabel' => 'VNDB ID',
			'library.vndbIdPrefix' => ({required Object id}) => 'VNDB ID · ${id}',
			'library.vndbHint' => 'v123',
			'library.invalidVndb' => 'Use v followed by digits.',
			'library.matchSaved' => 'VNDB match saved.',
			'library.unmatched' => 'Unmatched',
			'library.findVndb' => 'Search VNDB',
			'library.patch' => 'Patches',
			'library.noPatches' => 'No patches available.',
			'library.compose' => 'Compose',
			'library.composeBuild' => 'Compose build',
			'library.composePrompt' => ({required Object patch, required Object title}) => 'Apply ${patch} to a new build of ${title}?',
			'library.buildComposed' => 'Build composed.',
			'library.chooseCover' => 'Choose SteamGridDB cover',
			'library.reviewCover' => 'Review cover',
			'library.refreshCover' => 'Refresh cover',
			'library.removeCover' => 'Remove cover',
			'library.removeCoverPrompt' => 'Remove this selection and return to the provider’s cover?',
			'library.reviewRatings' => 'Check the preview and rate both categories before saving. The server keeps this exact image.',
			'library.sexualRating' => 'Sexual content',
			'library.violenceRating' => 'Violence',
			'library.saveCover' => 'Save cover',
			'library.coverChanged' => 'Cover updated.',
			'library.coverUnavailable' => 'This preview is unavailable or has changed. Try another image or refresh.',
			'library.coverConflictHint' => 'Refresh the preview or close and reload this title if another administrator updated the cover.',
			'library.coverPosition' => ({required Object current, required Object total}) => 'Image ${current} of ${total}',
			'library.lookup' => 'Look up',
			'library.chooseMatch' => 'Use this match',
			'library.search' => 'Search',
			'library.searchTitle' => 'Search by title',
			'library.dlsiteId' => 'DLsite product ID',
			'library.missingRecord' => 'This provider has no matching record.',
			'library.details' => 'Details',
			'library.artworkCount' => ({required Object count}) => 'Artwork results · ${count}',
			'library.metaOriginal' => 'original',
			'library.metaReleased' => 'released',
			'library.metaRating' => 'rating',
			'library.metaVotes' => 'votes',
			'overview.sessionsCard' => 'Sessions',
			'overview.capacity' => ({required Object total, required Object free}) => '${total} capacity · ${free} free',
			'overview.streamingHosts' => 'Streaming hosts',
			'overview.streamingHostsSubtitle' => 'Provisioned through the server configuration.',
			'overview.noHosts' => 'No hosts registered.',
			'overview.noSessions' => 'No open sessions.',
			'overview.stop' => 'Stop',
			'overview.detach' => 'Detach',
			'overview.stopSession' => 'Stop session',
			'overview.detachController' => 'Detach controller',
			'overview.stopWarning' => 'The game will close. Unsaved progress may be lost.',
			'overview.detachWarning' => 'The controller will lose access.',
			'overview.sessionUpdated' => 'Session updated.',
			'overview.recentJobs' => 'Recent jobs',
			'overview.recentJobsSubtitle' => 'Refreshes every 15 seconds.',
			'overview.jobHistory' => 'Job history',
			'overview.jobHelp' => 'Recent work in this server process. Refreshes every 15 seconds. Queued downloads continue after the browser closes.',
			'overview.jobEmpty' => 'No jobs recorded.',
			'overview.jobCancel' => 'Cancel download',
			'overview.jobRetry' => 'Retry download',
			'overview.cancelWarning' => 'Stop this transfer? A file that finished verification may already be in the inbox.',
			'overview.retryWarning' => 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.',
			'overview.sha256Prefix' => ({required Object hash}) => 'SHA-256 ${hash}',
			'storage.inbox' => 'Store inbox',
			'storage.inboxUnavailable' => 'Configure STORE_INBOX on the server to stage purchases.',
			'storage.inboxEmpty' => 'There are no staged downloads on this page.',
			'storage.inboxHelp' => 'Only completed store downloads appear here. Promoting unpacks a copy into the library and leaves the staged archive in the inbox.',
			'storage.inboxSummary' => ({required Object count, required Object size, required Object free}) => 'Files · ${count} · ${size} staged · ${free} free',
			'storage.verify' => 'Verify checksum',
			'storage.verified' => 'The file matches its original SHA-256 checksum.',
			'storage.damaged' => 'The checksum changed. Keep this file out of the library.',
			'storage.removeStaged' => 'Delete staged file',
			'storage.removeWarning' => ({required Object size}) => 'Permanently delete this ${size} download from the server inbox? The library will stay unchanged.',
			'storage.removed' => 'Staged file deleted.',
			'storage.deletionFailed' => 'Deletion failed.',
			'storage.promoteGame' => 'Promote to library',
			'storage.promotePatch' => 'Promote as patch',
			'storage.promoteGameHelp' => ({required Object target}) => 'Verify the SHA-256 checksum, unpack safely, and place the files in managed/${target}. Existing folders are never overwritten.',
			'storage.promotePatchHelp' => 'Verify the SHA-256 checksum, unpack safely, and place the files as a patch folder for the chosen library entry ID.',
			'storage.targetFolder' => 'Target folder name',
			'storage.entryId' => 'Library entry ID',
			'storage.invalidTargetName' => 'Enter a simple folder name without slashes or reserved characters.',
			'storage.invalidEntryId' => 'Enter a positive numeric library entry ID.',
			'storage.promoted' => 'Staged file promoted into the library.',
			'stores.storeAccounts' => 'Store accounts',
			'stores.noStores' => 'Install a store extension to connect an account.',
			'stores.disabled' => 'Disabled',
			'stores.invalidCredential' => 'Check the credential and approved download hosts.',
			'stores.connected' => 'Connected',
			'stores.noCredential' => 'No credential saved',
			'stores.addAccount' => 'Add account',
			'stores.addAccountTitle' => ({required Object store}) => 'Add ${store} account',
			'stores.defaultAccount' => 'Default',
			'stores.sync' => 'Sync',
			'stores.synced' => 'Store synchronized.',
			'stores.browse' => 'Browse',
			'stores.ownedGames' => 'Owned games',
			'stores.lastSync' => ({required Object time}) => 'Last sync · ${time}',
			'stores.noPurchases' => 'No purchases on this page. Sync to refresh the catalog.',
			'stores.notSyncedYet' => 'Catalog has not been synced yet. Sync to load your owned games.',
			'stores.catalogOnly' => 'Catalog only',
			'stores.idCatalogOnly' => ({required Object id}) => '${id} · Catalog only',
			'stores.steamDepotUnavailable' => 'Server DepotDownloader is not configured',
			'stores.steamUsernameRequired' => 'Add a Steam username to enable depot downloads',
			'stores.dlsiteWorkerUnavailable' => 'Server DLsite worker is not configured',
			'stores.uploads' => 'View uploads',
			'stores.uploadIdValue' => ({required Object id}) => 'Upload ID · ${id}',
			'stores.noUploads' => 'No uploads are available for this purchase.',
			'stores.uploadHelp' => 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.',
			'stores.download' => 'Download',
			'stores.downloadGame' => 'Download game',
			'stores.downloadPrompt' => ({required Object title}) => 'Download ${title} to the server?',
			'stores.downloadRequested' => 'Download requested.',
			'stores.mirror' => 'Mirror purchases',
			'stores.selectPage' => 'Select this page',
			'stores.selected' => ({required Object count}) => 'Selected · ${count}',
			'stores.review' => 'Review selection',
			'stores.changeSelection' => 'Change selection',
			'stores.stagingNotice' => ({required Object store}) => 'Download these files from ${store} to the server inbox, one at a time?',
			'stores.startMirror' => 'Download selected',
			'stores.stopAfter' => 'Stop after this file',
			'stores.stopping' => 'Stopping after this file',
			'stores.mirrorProgress' => ({required Object current, required Object total}) => 'Downloading ${current} of ${total}',
			'stores.stagedCount' => ({required Object count}) => 'Staged in the server inbox · ${count}',
			'stores.mirrorFailed' => ({required Object title}) => 'Download unconfirmed for ${title}. Check Jobs and the server inbox before retrying. No more downloads were started.',
			'stores.mirrorStopped' => 'Stopped. Remaining files were skipped.',
			'stores.reviewRemaining' => 'Review remaining files',
			'stores.staged' => 'Staged',
			'stores.unconfirmed' => 'Unconfirmed',
			'stores.skipped' => 'Skipped',
			'stores.catalogChanged' => 'This catalog changed. Close this window and refresh your purchases.',
			'stores.queue' => 'Queue on server',
			'stores.queueHelp' => 'Choose Download selected to keep this window open and stop on failure. Queue on server continues in Jobs while you are away and tries each file once.',
			'stores.queueLimit' => 'Select up to 100 files to queue on the server.',
			'stores.queued' => ({required Object count}) => 'Queued ${count} downloads. Monitor progress in Jobs.',
			'stores.unknownQueue' => 'The server could not confirm the queue. Check Jobs before trying again.',
			_ => null,
		};
	}
}
