///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

part of 'strings.g.dart';

// Path: <root>
typedef TranslationsEn = Translations; // ignore: unused_element
class Translations with BaseTranslations<AppLocale, Translations> {
	/// Returns the current translations of the given [context].
	///
	/// Usage:
	/// final t = Translations.of(context);
	static Translations of(BuildContext context) => InheritedLocaleData.of<AppLocale, Translations>(context).translations;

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

	/// en: 'Library'
	String get library => 'Library';

	/// en: 'Installed'
	String get installed => 'Installed';

	/// en: 'Downloads'
	String get downloads => 'Downloads';

	/// en: 'Settings'
	String get settings => 'Settings';

	/// en: 'Change server address'
	String get changeServer => 'Change server address';

	/// en: 'Saved after a successful connection.'
	String get changeServerHelp => 'Saved after a successful connection.';

	/// en: 'Search titles, tags and characters'
	String get search => 'Search titles, tags and characters';

	/// en: 'Play'
	String get play => 'Play';

	/// en: 'Stream'
	String get stream => 'Stream';

	/// en: 'Resume'
	String get resume => 'Resume';

	/// en: 'Install'
	String get install => 'Install';

	/// en: 'Stop'
	String get stop => 'Stop';

	/// en: 'Saves'
	String get saves => 'Saves';

	/// en: 'Patches'
	String get patches => 'Patches';

	/// en: 'Connect'
	String get connect => 'Connect';

	/// en: 'Disconnect'
	String get disconnect => 'Disconnect';

	/// en: 'Cancel'
	String get cancel => 'Cancel';

	/// en: 'Close'
	String get close => 'Close';

	/// en: 'Back'
	String get back => 'Back';

	/// en: 'Refresh'
	String get refresh => 'Refresh';

	/// en: 'Retry'
	String get retry => 'Retry';

	/// en: 'Available offline'
	String get downloaded => 'Available offline';

	/// en: 'Details'
	String get details => 'Details';

	/// en: 'Operation failed. Check your connection, permissions and available space.'
	String get error => 'Operation failed. Check your connection, permissions and available space.';

	/// en: 'Saves differ. Open Saves to choose which version to keep.'
	String get conflict => 'Saves differ. Open Saves to choose which version to keep.';

	/// en: 'Enter a profile and access token, or open offline.'
	String get profileRequired => 'Enter a profile and access token, or open offline.';

	/// en: 'Use an HTTPS server address without query parameters.'
	String get invalidServer => 'Use an HTTPS server address without query parameters.';

	/// en: 'Your visual novel library'
	String get welcomeHeading => 'Your visual novel\nlibrary';

	/// en: 'Install on this device or stream from your host.'
	String get welcomeBody => 'Install on this device or stream from your host.';

	/// en: 'Open a library'
	String get openLibrary => 'Open a library';

	/// en: 'Server address'
	String get serverAddress => 'Server address';

	/// en: 'Local profile'
	String get profileName => 'Local profile';

	/// en: 'Use a separate profile for each account.'
	String get profileHelp => 'Use a separate profile for each account.';

	/// en: 'Access token'
	String get accessToken => 'Access token';

	/// en: 'Kept in memory for this session.'
	String get tokenHelp => 'Kept in memory for this session.';

	/// en: 'Open offline'
	String get openOffline => 'Open offline';

	/// en: 'Passphrase'
	String get passphrase => 'Passphrase';

	/// en: 'At least 12 printable ASCII characters'
	String get asciiMinimum => 'At least 12 printable ASCII characters';

	/// en: 'At least 12 characters'
	String get lengthMinimum => 'At least 12 characters';

	/// en: 'Unable to open library.'
	String get openFailure => 'Unable to open library.';

	/// en: 'Connected'
	String get connected => 'Connected';

	/// en: 'Offline'
	String get offline => 'Offline';

	/// en: 'Open installed Steam games'
	String get openSteam => 'Open installed Steam games';

	/// en: 'Search installed Steam games'
	String get searchSteam => 'Search installed Steam games';

	/// en: 'No installed Steam games found.'
	String get noSteam => 'No installed Steam games found.';

	/// en: 'Carousel'
	String get carousel => 'Carousel';

	/// en: 'Grid'
	String get gridView => 'Grid';

	/// en: 'Refresh failed. Showing the last synced library.'
	String get refreshFailed => 'Refresh failed. Showing the last synced library.';

	/// en: 'Offline · Showing downloaded library data'
	String get offlineLibrary => 'Offline · Showing downloaded library data';

	/// en: 'Syncing library…'
	String get syncingLibrary => 'Syncing library…';

	/// en: 'No matches'
	String get noMatches => 'No matches';

	/// en: 'No games installed on this device.'
	String get nothingInstalled => 'No games installed on this device.';

	/// en: 'Your library is empty.'
	String get emptyLibrary => 'Your library is empty.';

	/// en: 'Tags'
	String get tags => 'Tags';

	/// en: 'Show content tags'
	String get contentTags => 'Show content tags';

	/// en: 'Editions'
	String get editions => 'Editions';

	/// en: 'Publishers'
	String get publishers => 'Publishers';

	/// en: 'Screenshots'
	String get screenshots => 'Screenshots';

	/// en: 'Characters'
	String get characters => 'Characters';

	/// en: 'Releases & patches'
	String get releases => 'Releases & patches';

	/// en: 'Related titles'
	String get relations => 'Related titles';

	/// en: 'Links'
	String get links => 'Links';

	/// en: '[Spoiler hidden]'
	String get spoilerHidden => '[Spoiler hidden]';

	/// en: 'Metadata unavailable'
	String get metadataMissing => 'Metadata unavailable';

	/// en: 'Added to downloads.'
	String get addedToDownloads => 'Added to downloads.';

	/// en: 'Original build'
	String get originalBuild => 'Original build';

	/// en: 'Roll back'
	String get rollback => 'Roll back';

	/// en: 'Return to the previous installation?'
	String get rollbackPrompt => 'Return to the previous installation?';

	/// en: 'Save locations'
	String get saveLocations => 'Save locations';

	/// en: 'Optional. Enter a trusted local Ludusavi manifest and its exact game name to replace automatic discovery.'
	String get manifestHelp => 'Optional. Enter a trusted local Ludusavi manifest and its exact game name to replace automatic discovery.';

	/// en: 'Absolute manifest path'
	String get manifestPath => 'Absolute manifest path';

	/// en: 'Game name in manifest'
	String get manifestTitle => 'Game name in manifest';

	/// en: 'Use automatic discovery'
	String get discoverSaves => 'Use automatic discovery';

	/// en: 'Additional save folders'
	String get extraSaveFolders => 'Additional save folders';

	/// en: 'One folder per line, relative to the game executable. Include only dedicated save folders, such as UserData/Slots.'
	String get extraSaveHelp => 'One folder per line, relative to the game executable. Include only dedicated save folders, such as UserData/Slots.';

	/// en: 'Include named Windows registry values'
	String get syncRegistry => 'Include named Windows registry values';

	/// en: 'Requires a matching save key in the manifest. Enter one approved value per line, such as HKEY_CURRENT_USER/Software/Studio/Game/Progress. Never include account details.'
	String get registryHelp => 'Requires a matching save key in the manifest. Enter one approved value per line, such as HKEY_CURRENT_USER/Software/Studio/Game/Progress. Never include account details.';

	/// en: 'Registry values'
	String get registryValues => 'Registry values';

	/// en: 'Review locations'
	String get reviewSaves => 'Review locations';

	/// en: 'Save locations for this game'
	String get confirmSaves => 'Save locations for this game';

	/// en: 'These files and values may be uploaded. Restoring a version can replace or remove local files in the selected locations.'
	String get reviewSaveHelp => 'These files and values may be uploaded. Restoring a version can replace or remove local files in the selected locations.';

	/// en: 'Automatic discovery'
	String get automaticSaves => 'Automatic discovery';

	/// en: 'Check the extra folders. Use distinct game-relative paths without links or parent directories.'
	String get invalidSaveFolder => 'Check the extra folders. Use distinct game-relative paths without links or parent directories.';

	/// en: 'Check the local manifest, exact title and compatible save rules.'
	String get invalidManifest => 'Check the local manifest, exact title and compatible save rules.';

	/// en: 'Check the registry keys and value names. Only approved game values are allowed.'
	String get invalidRegistry => 'Check the registry keys and value names. Only approved game values are allowed.';

	/// en: 'Save rules need review. Open Save locations and confirm the current manifest.'
	String get reviewManifestAgain => 'Save rules need review. Open Save locations and confirm the current manifest.';

	/// en: 'Save locations updated.'
	String get rulesSaved => 'Save locations updated.';

	/// en: 'Automatic save discovery restored.'
	String get discoveryRestored => 'Automatic save discovery restored.';

	/// en: 'Keep local version and upload'
	String get keepAndUpload => 'Keep local version and upload';

	/// en: 'Keep local'
	String get keepLocal => 'Keep local';

	/// en: 'Restore saves'
	String get restoreSaves => 'Restore saves';

	/// en: 'Make local saves the current version for other devices?'
	String get uploadPrompt => 'Make local saves the current version for other devices?';

	/// en: 'Replace local saves with this version and make it current on the server?'
	String get restorePrompt => 'Replace local saves with this version and make it current on the server?';

	/// en: 'Saves synchronized.'
	String get savesSynced => 'Saves synchronized.';

	/// en: 'No available hosts. Check host status and access.'
	String get noHosts => 'No available hosts. Check host status and access.';

	/// en: 'Close the hosted game? Unsaved progress may be lost.'
	String get stopPrompt => 'Close the hosted game? Unsaved progress may be lost.';

	/// en: 'Stream disconnected. Choose Stream to reconnect.'
	String get streamLost => 'Stream disconnected. Choose Stream to reconnect.';

	/// en: 'Update or repair'
	String get repair => 'Update or repair';

	/// en: 'Disconnect and keep playing later'
	String get detach => 'Disconnect and keep playing later';

	/// en: 'No pending downloads'
	String get noDownloads => 'No pending downloads';

	/// en: 'Base game'
	String get baseGame => 'Base game';

	/// en: 'Paused after an error'
	String get pausedAfterError => 'Paused after an error';

	/// en: 'A save restore was interrupted. Recover the previous saves before syncing or updating this game.'
	String get saveRecoveryRequired => 'A save restore was interrupted. Recover the previous saves before syncing or updating this game.';

	/// en: 'Queued'
	String get queued => 'Queued';

	/// en: 'None'
	String get none => 'None';

	/// en: 'Mild'
	String get mild => 'Mild';

	/// en: 'All'
	String get all => 'All';

	/// en: 'Reduce transparency'
	String get reduceTransparency => 'Reduce transparency';

	/// en: 'Show technical tags'
	String get technicalTags => 'Show technical tags';

	/// en: 'Show sexual tags'
	String get sexualTags => 'Show sexual tags';

	/// en: 'Spoilers'
	String get spoilers => 'Spoilers';

	/// en: 'Sexual imagery'
	String get sexualImages => 'Sexual imagery';

	/// en: 'Violent imagery'
	String get violentImages => 'Violent imagery';

	/// en: 'Remote play'
	String get remotePlay => 'Remote play';

	/// en: 'Use WebRTC instead of WebSockets'
	String get preferWebRtc => 'Use WebRTC instead of WebSockets';

	/// en: 'Request 60 fps instead of 30'
	String get highFrameRate => 'Request 60 fps instead of 30';

	/// en: 'Use software decoding'
	String get softwareDecode => 'Use software decoding';

	/// en: 'Local play'
	String get localPlay => 'Local play';

	/// en: 'Synchronize saves on launch and exit'
	String get syncAutomatically => 'Synchronize saves on launch and exit';

	/// en: 'Use Wine instead of UMU'
	String get useWine => 'Use Wine instead of UMU';

	/// en: 'Japanese locale'
	String get japaneseLocale => 'Japanese locale';

	/// en: 'Proton directory'
	String get protonPath => 'Proton directory';

	/// en: 'Current · '
	String get currentSave => 'Current · ';

	/// en: 'Conflict · '
	String get conflictingSave => 'Conflict · ';

	/// en: '(one) {$n file} (other) {$n files}'
	String saveFileCount({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: '${n} file',
		other: '${n} files',
	);

	/// en: '(one) {$n byte} (other) {$n bytes}'
	String saveByteCount({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: '${n} byte',
		other: '${n} bytes',
	);

	/// en: '$heading$date $files · $bytes'
	String saveDescription({required Object heading, required Object date, required Object files, required Object bytes}) => '${heading}${date}\n${files} · ${bytes}';

	/// en: '$length min'
	String durationMinutes({required Object length}) => '${length} min';

	/// en: 'Screenshot $number'
	String numberedScreenshot({required Object number}) => 'Screenshot ${number}';

	/// en: 'Suspended'
	String get sessionSuspended => 'Suspended';

	/// en: 'Playing now'
	String get sessionRunning => 'Playing now';

	/// en: 'Awaiting connection'
	String get sessionWaiting => 'Awaiting connection';

	/// en: 'Closing session…'
	String get sessionClosing => 'Closing session…';

	/// en: 'Another session may still be open. Close it and retry before sharing this device.'
	String get sessionInUse => 'Another session may still be open. Close it and retry before sharing this device.';

	/// en: 'Could not close the session. Files may still be accessible. Close any programs using them, then retry before sharing this device.'
	String get sessionCleanupFailed => 'Could not close the session. Files may still be accessible. Close any programs using them, then retry before sharing this device.';

	/// en: 'Take over'
	String get takeOver => 'Take over';

	/// en: 'Connecting to $host will replace the current connection. Continue?'
	String takeOverPrompt({required Object host}) => 'Connecting to ${host} will replace the current connection. Continue?';

	/// en: 'The session has changed. Open Stream to check the host.'
	String get sessionChanged => 'The session has changed. Open Stream to check the host.';

	/// en: 'All Games'
	String get allGames => 'All Games';

	/// en: 'Server'
	String get server => 'Server';

	/// en: 'Stores'
	String get stores => 'Stores';

	/// en: 'Connect Server'
	String get connectServer => 'Connect Server';

	/// en: 'Not connected to a server'
	String get notConnected => 'Not connected to a server';

	/// en: 'Connect to a server to install and manage downloads.'
	String get connectForDownloads => 'Connect to a server to install and manage downloads.';

	/// en: 'Add Game'
	String get addGame => 'Add Game';

	/// en: 'Admin'
	String get admin => 'Admin';

	/// en: 'Player'
	String get player => 'Player';

	/// en: 'Theme'
	String get theme => 'Theme';

	/// en: 'Dark'
	String get themeDark => 'Dark';

	/// en: 'Light'
	String get themeLight => 'Light';

	/// en: 'System'
	String get themeSystem => 'System';

	/// en: 'Sign in with $provider'
	String signInWith({required Object provider}) => 'Sign in with ${provider}';

	/// en: 'Sign in with Browser (SSO)'
	String get signInWithBrowser => 'Sign in with Browser (SSO)';

	/// en: 'Use username & password'
	String get useUsernamePassword => 'Use username & password';

	/// en: 'Username'
	String get username => 'Username';

	/// en: 'Password'
	String get password => 'Password';

	/// en: 'Sign in'
	String get signIn => 'Sign in';

	/// en: 'Create administrator account'
	String get createAdminAccount => 'Create administrator account';

	/// en: 'At least 12 characters'
	String get passwordMinimum => 'At least 12 characters';

	/// en: 'This server uses an external sign-in proxy. Complete authentication through your proxy and retry.'
	String get externalProxyNotice => 'This server uses an external sign-in proxy. Complete authentication through your proxy and retry.';

	/// en: 'Enter the code shown in your browser:'
	String get pairingCodePrompt => 'Enter the code shown in your browser:';

	/// en: 'Approve device'
	String get pairingApproveDevice => 'Approve device';

	/// en: 'Approve Device Pairing'
	String get pairingDeviceHeading => 'Approve Device Pairing';

	/// en: 'Device Sign-In Code'
	String get pairingHandoffHeading => 'Device Sign-In Code';

	/// en: 'Approve "$device" to generate a one-time pairing code valid for $seconds seconds.'
	String pairingHandoffBody({required Object device, required Object seconds}) => 'Approve "${device}" to generate a one-time pairing code valid for ${seconds} seconds.';

	/// en: 'Approve & Generate Code'
	String get pairingGenerateCode => 'Approve & Generate Code';

	/// en: 'Pairing code'
	String get pairingUserCodeLabel => 'Pairing code';

	/// en: 'Verify Code'
	String get pairingVerifyCode => 'Verify Code';

	/// en: 'Open Browser Again'
	String get pairingOpenBrowser => 'Open Browser Again';

	/// en: 'Waiting for browser approval…'
	String get pairingWaiting => 'Waiting for browser approval…';

	/// en: 'Approve'
	String get pairingApprove => 'Approve';

	/// en: 'Deny'
	String get pairingDeny => 'Deny';

	/// en: 'Device approved. You can close this tab.'
	String get pairingApproved => 'Device approved. You can close this tab.';

	/// en: 'Device pairing denied.'
	String get pairingDenied => 'Device pairing denied.';

	/// en: 'Pairing session expired. Start again.'
	String get pairingExpired => 'Pairing session expired. Start again.';

	/// en: 'Could not complete pairing.'
	String get pairingFailed => 'Could not complete pairing.';

	/// en: 'Sign-in was cancelled or denied.'
	String get authOidcDenied => 'Sign-in was cancelled or denied.';

	/// en: 'Your account does not have access to this server.'
	String get authOidcForbidden => 'Your account does not have access to this server.';

	/// en: 'Single sign-on failed. Please try again.'
	String get authOidcFailed => 'Single sign-on failed. Please try again.';

	/// en: 'Invalid username or password.'
	String get authLoginFailed => 'Invalid username or password.';

	/// en: 'Could not create the administrator account.'
	String get authSetupFailed => 'Could not create the administrator account.';

	/// en: 'Could not reach the authentication service.'
	String get authStatusFailed => 'Could not reach the authentication service.';

	/// en: 'Enter a valid HTTPS server address (or loopback HTTP).'
	String get authServerRequired => 'Enter a valid HTTPS server address (or loopback HTTP).';

	/// en: 'Used in memory for sign-in only. Never saved outside the vault.'
	String get vaultServerHelp => 'Used in memory for sign-in only. Never saved outside the vault.';

	/// en: 'All Accounts'
	String get allAccounts => 'All Accounts';

	/// en: 'Show Hidden'
	String get showHidden => 'Show Hidden';

	/// en: 'Download to Server'
	String get downloadToServer => 'Download to Server';

	/// en: 'Hide'
	String get hideItem => 'Hide';

	/// en: 'Unhide'
	String get unhideItem => 'Unhide';

	/// en: 'Hidden'
	String get hidden => 'Hidden';

	/// en: 'No titles found in this store.'
	String get storeEmpty => 'No titles found in this store.';

	/// en: 'Queued download on server.'
	String get storeQueued => 'Queued download on server.';

	/// en: 'Could not sync store catalog.'
	String get storeSyncFailed => 'Could not sync store catalog.';

	/// en: 'Edit Game'
	String get editGame => 'Edit Game';

	/// en: 'Remove Game'
	String get removeGame => 'Remove Game';

	/// en: 'Remove "$title" from your shelf? Files on disk will not be deleted.'
	String removeGamePrompt({required Object title}) => 'Remove "${title}" from your shelf? Files on disk will not be deleted.';

	/// en: 'Game title'
	String get gameTitle => 'Game title';

	/// en: 'Game folder path'
	String get gameFolder => 'Game folder path';

	/// en: 'Executable path'
	String get gameExecutable => 'Executable path';

	/// en: 'Detected executables'
	String get detectedExecutables => 'Detected executables';

	/// en: 'Cover image path (optional)'
	String get coverImagePath => 'Cover image path (optional)';

	/// en: 'Steam App ID (optional)'
	String get steamAppIdOptional => 'Steam App ID (optional)';

	/// en: 'Open Folder'
	String get openFolder => 'Open Folder';

	/// en: 'Save'
	String get save => 'Save';

	/// en: 'Remove'
	String get remove => 'Remove';

	/// en: 'Enter a game title, folder path, and executable.'
	String get folderRequired => 'Enter a game title, folder path, and executable.';

	/// en: 'Game folder not found on this device.'
	String get folderMissing => 'Game folder not found on this device.';

	/// en: 'Executable not found inside the game folder.'
	String get executableMissing => 'Executable not found inside the game folder.';

	/// en: 'VNDB Match'
	String get vndbMatch => 'VNDB Match';

	/// en: 'Change Cover'
	String get changeCover => 'Change Cover';

	/// en: 'Edit Title'
	String get editTitle => 'Edit Title';

	/// en: 'Cover (600×900)'
	String get artworkCoverSlot => 'Cover (600×900)';

	/// en: 'Hero'
	String get artworkHeroSlot => 'Hero';

	/// en: 'Choose match'
	String get chooseMatch => 'Choose match';

	/// en: 'Review Artwork'
	String get reviewCover => 'Review Artwork';

	/// en: 'Save Artwork'
	String get saveCover => 'Save Artwork';

	/// en: 'Remove Artwork'
	String get removeCover => 'Remove Artwork';

	/// en: 'Remove the reviewed artwork for this slot?'
	String get removeCoverPrompt => 'Remove the reviewed artwork for this slot?';

	/// en: 'Artwork unavailable or failed validation.'
	String get coverUnavailable => 'Artwork unavailable or failed validation.';

	/// en: 'Another administrator may have updated this artwork. Refresh and review again.'
	String get coverConflictHint => 'Another administrator may have updated this artwork. Refresh and review again.';

	/// en: '$current of $total'
	String coverPosition({required Object current, required Object total}) => '${current} of ${total}';

	/// en: 'Confirm ratings for this image'
	String get reviewRatings => 'Confirm ratings for this image';

	/// en: 'Sexual'
	String get sexualRating => 'Sexual';

	/// en: 'Violence'
	String get violenceRating => 'Violence';

	/// en: 'Title updated.'
	String get titleOverrideSaved => 'Title updated.';

	/// en: 'VNDB match saved.'
	String get matchSaved => 'VNDB match saved.';

	/// en: 'No patches available.'
	String get noPatches => 'No patches available.';

	/// en: 'Apply Patch'
	String get composeBuild => 'Apply Patch';

	/// en: 'Build "$patch" for "$title"?'
	String composePrompt({required Object patch, required Object title}) => 'Build "${patch}" for "${title}"?';

	/// en: 'Patch build prepared.'
	String get buildComposed => 'Patch build prepared.';

	/// en: 'Search title'
	String get searchTitle => 'Search title';

	/// en: 'Record not found.'
	String get missingRecord => 'Record not found.';

	/// en: '$count images'
	String artworkCount({required Object count}) => '${count} images';

	/// en: 'Previous'
	String get previousPage => 'Previous';

	/// en: 'Next'
	String get nextPage => 'Next';

	/// en: 'Page $page'
	String pageNumber({required Object page}) => 'Page ${page}';

	/// en: 'Steam'
	String get steam => 'Steam';

	/// en: 'Steam Games'
	String get steamDiscovery => 'Steam Games';

	/// en: 'Confirm'
	String get confirm => 'Confirm';

	/// en: 'A value is required.'
	String get valueRequired => 'A value is required.';

	/// en: 'Unknown'
	String get unknownSize => 'Unknown';

	/// en: 'The server could not complete this request. Check your connection and permissions.'
	String get adminError => 'The server could not complete this request. Check your connection and permissions.';

	/// en: 'Sign in again to continue.'
	String get adminExpired => 'Sign in again to continue.';

	/// en: 'This account or browser origin does not have access.'
	String get adminForbidden => 'This account or browser origin does not have access.';

	/// en: 'Too many requests. Wait before retrying.'
	String get adminTooManyRequests => 'Too many requests. Wait before retrying.';

	/// en: 'Browser access is unavailable. Check the server configuration.'
	String get adminUnavailable => 'Browser access is unavailable. Check the server configuration.';

	/// en: 'Check the entered values and try again.'
	String get adminBadRequest => 'Check the entered values and try again.';

	/// en: 'The extension or its credential changed. Review the current installation before trying again.'
	String get staleExtensionReview => 'The extension or its credential changed. Review the current installation before trying again.';

	/// en: 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.'
	String get downloadSteamSessionRequired => 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.';

	/// en: 'Steam app is unavailable for this account or selected operating system.'
	String get downloadSteamAppUnavailable => 'Steam app is unavailable for this account or selected operating system.';

	/// en: 'Store sign-in expired or was rejected. Reconnect this account in Settings.'
	String get downloadStoreSessionExpired => 'Store sign-in expired or was rejected. Reconnect this account in Settings.';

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

	/// en: 'Queued'
	String get downloadPhaseQueued => 'Queued';

	/// en: 'Downloading'
	String get downloadPhaseDownloading => 'Downloading';

	/// en: 'Packing archive'
	String get downloadPhasePacking => 'Packing archive';

	/// en: 'Verifying'
	String get downloadPhaseVerifying => 'Verifying';

	/// en: 'Importing'
	String get downloadPhaseImporting => 'Importing';

	/// en: 'Cancelling'
	String get downloadPhaseCancelling => 'Cancelling';

	/// en: 'Part $part/$parts'
	String downloadPartProgress({required Object part, required Object parts}) => 'Part ${part}/${parts}';

	/// en: '$downloaded / $total'
	String downloadBytesProgress({required Object downloaded, required Object total}) => '${downloaded} / ${total}';

	/// en: '$percent%'
	String downloadPercent({required Object percent}) => '${percent}%';

	/// en: 'Downloading…'
	String get downloadingToServer => 'Downloading…';

	/// en: 'This Device'
	String get thisDevice => 'This Device';

	/// en: 'No downloads available here'
	String get downloadsUnavailableTitle => 'No downloads available here';

	/// en: 'Device transfers are available on desktop apps. Server store downloads require administrator access.'
	String get downloadsUnavailableBody => 'Device transfers are available on desktop apps. Server store downloads require administrator access.';

	/// en: 'Server Store Downloads'
	String get serverStoreDownloads => 'Server Store Downloads';

	/// en: 'Needs Attention'
	String get needsAttention => 'Needs Attention';

	/// en: 'Scan Library'
	String get scanLibrary => 'Scan Library';

	/// en: 'Library scanned ($count items).'
	String libraryScanned({required Object count}) => 'Library scanned (${count} items).';

	/// en: 'Install as Game'
	String get installAsGame => 'Install as Game';

	/// en: 'Apply Patch'
	String get applyPatch => 'Apply Patch';

	/// en: 'Verify'
	String get verify => 'Verify';

	/// en: 'Delete'
	String get delete => 'Delete';

	/// en: 'No server store downloads recorded.'
	String get noServerDownloads => 'No server store downloads recorded.';

	/// en: 'No items need attention.'
	String get noAttentionItems => 'No items need attention.';

	/// en: 'Configure STORE_INBOX on the server to stage store downloads.'
	String get inboxUnavailable => 'Configure STORE_INBOX on the server to stage store downloads.';

	/// en: '$count staged · $size used · $free free'
	String inboxSummary({required Object count, required Object size, required Object free}) => '${count} staged · ${size} used · ${free} free';

	/// en: 'Folder already exists'
	String get attentionDestinationExists => 'Folder already exists';

	/// en: 'Patch or non-game archive'
	String get attentionPatchOrNonGame => 'Patch or non-game archive';

	/// en: 'Automatic import failed'
	String get attentionImportFailed => 'Automatic import failed';

	/// en: 'The file matches its original SHA-256 checksum.'
	String get checksumVerified => 'The file matches its original SHA-256 checksum.';

	/// en: 'The checksum changed. Keep this file out of the library.'
	String get checksumDamaged => 'The checksum changed. Keep this file out of the library.';

	/// en: 'Delete staged file'
	String get removeStagedTitle => 'Delete staged file';

	/// en: 'Permanently delete this $size download from the server inbox? The library will stay unchanged.'
	String removeStagedWarning({required Object size}) => 'Permanently delete this ${size} download from the server inbox? The library will stay unchanged.';

	/// en: 'Staged file deleted.'
	String get stagedRemoved => 'Staged file deleted.';

	/// en: 'Deletion failed.'
	String get stagedDeletionFailed => 'Deletion failed.';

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

	/// en: 'Staged archive promoted into the library.'
	String get stagedPromoted => 'Staged archive promoted into the library.';

	/// en: 'Cancel download'
	String get cancelDownload => 'Cancel download';

	/// en: 'Retry download'
	String get retryDownload => 'Retry download';

	/// en: 'Stop this transfer? A file that finished verification may already be in the inbox.'
	String get cancelDownloadWarning => 'Stop this transfer? A file that finished verification may already be in the inbox.';

	/// en: 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.'
	String get retryDownloadWarning => 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.';

	/// en: 'SHA-256 $hash'
	String sha256Prefix({required Object hash}) => 'SHA-256 ${hash}';

	/// en: 'General'
	String get general => 'General';

	/// en: 'Appearance'
	String get appearance => 'Appearance';

	/// en: 'Content & Spoilers'
	String get contentAndSpoilers => 'Content & Spoilers';

	/// en: 'Runner'
	String get runner => 'Runner';

	/// en: 'Server (Admin)'
	String get serverAdmin => 'Server (Admin)';

	/// en: 'Connected Stores'
	String get connectedStores => 'Connected Stores';

	/// en: 'Extensions & Metadata'
	String get extensionsAndMetadata => 'Extensions & Metadata';

	/// en: 'Storage'
	String get storage => 'Storage';

	/// en: 'Hosts & Sessions'
	String get hostsAndSessions => 'Hosts & Sessions';

	/// en: 'Devices & API Keys'
	String get devicesAndApiKeys => 'Devices & API Keys';

	/// en: 'Sign Out'
	String get signOut => 'Sign Out';

	/// en: 'Steam Library'
	String get steamLibrary => 'Steam Library';

	/// en: 'Change Password'
	String get changePassword => 'Change Password';

	/// en: 'Set Fallback Admin Password'
	String get setFallbackPassword => 'Set Fallback Admin Password';

	/// en: 'Current password'
	String get currentPassword => 'Current password';

	/// en: 'New password'
	String get newPassword => 'New password';

	/// en: 'Password updated.'
	String get passwordUpdated => 'Password updated.';

	/// en: 'Could not update password. Check your entries and try again.'
	String get passwordUpdateFailed => 'Could not update password. Check your entries and try again.';

	/// en: 'Update your account password (minimum 12 characters).'
	String get passwordDescription => 'Update your account password (minimum 12 characters).';

	/// en: 'Set or rotate the emergency password for username/password sign-in.'
	String get fallbackPasswordDescription => 'Set or rotate the emergency password for username/password sign-in.';

	/// en: 'Install a store extension to connect an account.'
	String get noStoresInstalled => 'Install a store extension to connect an account.';

	/// en: 'Enabled'
	String get extEnabled => 'Enabled';

	/// en: 'Disabled'
	String get extDisabled => 'Disabled';

	/// en: 'Disable'
	String get extDisable => 'Disable';

	/// en: 'Enable'
	String get extEnable => 'Enable';

	/// en: 'Remove extension'
	String get extRemoveTitle => 'Remove extension';

	/// en: 'Remove $id $version from this server? This also deletes its saved credential and cached purchases. Repository · $repository'
	String extRemoveWarning({required Object id, required Object version, required Object repository}) => 'Remove ${id} ${version} from this server? This also deletes its saved credential and cached purchases.\n\nRepository · ${repository}';

	/// en: 'Repositories'
	String get repositories => 'Repositories';

	/// en: 'Built-in and third-party HTTPS extension sources (index.json).'
	String get repositoriesSubtitle => 'Built-in and third-party HTTPS extension sources (index.json).';

	/// en: 'Add repository'
	String get addRepository => 'Add repository';

	/// en: 'Enter an HTTPS URL ending in /index.json. Repositories and hosts can also be configured via EXTENSION_REPOSITORIES and EXTENSION_HOSTS on the server.'
	String get addRepositoryHelp => 'Enter an HTTPS URL ending in /index.json. Repositories and hosts can also be configured via EXTENSION_REPOSITORIES and EXTENSION_HOSTS on the server.';

	/// en: 'Review repository'
	String get repoReviewTitle => 'Review repository';

	/// en: 'Repository index.json URL'
	String get repoUrlLabel => 'Repository index.json URL';

	/// en: 'Enter an HTTPS URL ending in /index.json without query parameters or credentials.'
	String get repoUrlInvalid => 'Enter an HTTPS URL ending in /index.json without query parameters or credentials.';

	/// en: 'Only add repositories you have reviewed. Approved hosts are added to this server's allowed HTTPS hosts for extensions.'
	String get repoTrustWarning => 'Only add repositories you have reviewed. Approved hosts are added to this server\'s allowed HTTPS hosts for extensions.';

	/// en: 'Extensions found ($count)'
	String repoExtensionsFound({required Object count}) => 'Extensions found (${count})';

	/// en: 'Approved HTTPS hosts'
	String get repoApprovedHostsTitle => 'Approved HTTPS hosts';

	/// en: 'No external hosts declared.'
	String get repoNoHostsDeclared => 'No external hosts declared.';

	/// en: 'New'
	String get repoHostNew => 'New';

	/// en: 'Additional allowed hosts (optional, e.g. download/cover CDNs)'
	String get repoExtraHostsLabel => 'Additional allowed hosts (optional, e.g. download/cover CDNs)';

	/// en: 'Invalid hostname: $host'
	String repoHostInvalid({required Object host}) => 'Invalid hostname: ${host}';

	/// en: 'At most 32 hosts can be approved for one repository.'
	String get repoTooManyHosts => 'At most 32 hosts can be approved for one repository.';

	/// en: 'Added in Settings'
	String get repoSourceUi => 'Added in Settings';

	/// en: 'Server config'
	String get repoSourceEnv => 'Server config';

	/// en: 'Approved hosts · $hosts'
	String repoHostsLine({required Object hosts}) => 'Approved hosts · ${hosts}';

	/// en: 'Remove repository'
	String get removeRepositoryTitle => 'Remove repository';

	/// en: 'Remove $url from this server? Extensions installed from it must be removed first.'
	String removeRepositoryPrompt({required Object url}) => 'Remove ${url} from this server? Extensions installed from it must be removed first.';

	/// en: 'Repository added.'
	String get repoAddedNotice => 'Repository added.';

	/// en: 'Repository removed.'
	String get repoRemovedNotice => 'Repository removed.';

	/// en: 'Remove extensions installed from this repository before removing it.'
	String get repoInUseError => 'Remove extensions installed from this repository before removing it.';

	/// en: 'This repository is already configured.'
	String get repoAlreadyExistsError => 'This repository is already configured.';

	/// en: 'Continue'
	String get continueAction => 'Continue';

	/// en: 'No extensions available.'
	String get noExtensionsAvailable => 'No extensions available.';

	/// en: 'Update'
	String get extUpdate => 'Update';

	/// en: 'Different source'
	String get extDifferentSource => 'Different source';

	/// en: '$action extension'
	String extInstallTitle({required Object action}) => '${action} extension';

	/// en: 'Edit'
	String get edit => 'Edit';

	/// en: 'Done'
	String get done => 'Done';

	/// en: 'Metadata'
	String get metadata => 'Metadata';

	/// en: 'Extensions'
	String get extensions => 'Extensions';

	/// en: 'Storage & Hosts'
	String get storageAndHosts => 'Storage & Hosts';

	/// en: 'Security'
	String get security => 'Security';

	/// en: 'Sign-in'
	String get signInSection => 'Sign-in';

	/// en: 'Installed'
	String get extInstalledTab => 'Installed';

	/// en: 'Browse'
	String get extBrowseTab => 'Browse';

	/// en: 'Update all'
	String get extUpdateAll => 'Update all';

	/// en: 'available'
	String get extUpdateAvailable => 'available';

	/// en: 'Update $version available'
	String extVersionAvailable({required Object version}) => 'Update ${version} available';

	/// en: 'Extension updates available'
	String get extUpdateAvailableDot => 'Extension updates available';

	/// en: 'Updated $updated. Failed: $failed'
	String extUpdatePartialNotice({required Object updated, required Object failed}) => 'Updated ${updated}. Failed: ${failed}';

	/// en: 'Update $count extensions'
	String extUpdateAllTitle({required Object count}) => 'Update ${count} extensions';

	/// en: 'Updated $count extensions.'
	String extUpdatedNotice({required Object count}) => 'Updated ${count} extensions.';

	/// en: 'Read'
	String get scopeRead => 'Read';

	/// en: 'Download'
	String get scopeDownload => 'Download';

	/// en: 'Saves'
	String get scopeSaves => 'Saves';

	/// en: 'Sessions'
	String get scopeSessions => 'Sessions';

	/// en: 'Host'
	String get scopeHost => 'Host';

	/// en: 'API key'
	String get extApiKeyButton => 'API key';

	/// en: 'API key connected'
	String get extApiKeyConnected => 'API key connected';

	/// en: 'Browse stores'
	String get extBrowseStores => 'Browse stores';

	/// en: 'Built-in'
	String get repoBuiltIn => 'Built-in';

	/// en: 'Included with server'
	String get repoBuiltInSubtitle => 'Included with server';

	/// en: 'All repositories'
	String get repoAllSources => 'All repositories';

	/// en: '$count extensions'
	String repoExtensionCount({required Object count}) => '${count} extensions';

	/// en: 'Set password…'
	String get setPasswordAction => 'Set password…';

	/// en: 'Change password…'
	String get changePasswordAction => 'Change password…';

	/// en: 'Connected accounts for installed store extensions.'
	String get storesTabSubtitle => 'Connected accounts for installed store extensions.';

	/// en: '$count accounts'
	String storeAccountCount({required Object count}) => '${count} accounts';

	/// en: 'Trust $id $version from $url? The server will run this extension.'
	String extTrustPrompt({required Object id, required Object version, required Object url}) => 'Trust ${id} ${version} from ${url}? The server will run this extension.';

	/// en: 'Network access · $hosts'
	String extNetworkAccess({required Object hosts}) => 'Network access · ${hosts}';

	/// en: 'Credential destination · $host'
	String extCredentialDestination({required Object host}) => 'Credential destination · ${host}';

	/// en: 'JSON import only'
	String get jsonImportOnly => 'JSON import only';

	/// en: 'Repository · $repository'
	String extRepositoryLine({required Object repository}) => 'Repository · ${repository}';

	/// en: 'SHA-256 $digest'
	String extSha256Block({required Object digest}) => 'SHA-256\n${digest}';

	/// en: '$id installed.'
	String extInstalledNotice({required Object id}) => '${id} installed.';

	/// en: 'Missing review information.'
	String get extMissingReview => 'Missing review information.';

	/// en: 'Clear credential'
	String get clearCredential => 'Clear credential';

	/// en: 'Disconnect $id? $description'
	String extDisconnectPrompt({required Object id, required Object description}) => 'Disconnect ${id}?\n\n${description}';

	/// en: 'Connect $id'
	String extConnectTitle({required Object id}) => 'Connect ${id}';

	/// en: 'Metadata export (JSON)'
	String get metadataExport => 'Metadata export (JSON)';

	/// en: 'Purchase export (JSON)'
	String get purchaseExport => 'Purchase export (JSON)';

	/// en: 'Import metadata'
	String get importMetadata => 'Import metadata';

	/// en: 'Replace metadata'
	String get replaceMetadata => 'Replace metadata';

	/// en: 'Import purchases'
	String get importPurchases => 'Import purchases';

	/// en: 'Replace purchases'
	String get replacePurchases => 'Replace purchases';

	/// en: 'Replace credential'
	String get replaceCredential => 'Replace credential';

	/// en: 'Check the credential and approved download hosts.'
	String get invalidCredential => 'Check the credential and approved download hosts.';

	/// en: 'No credential saved'
	String get noCredential => 'No credential saved';

	/// en: 'Add account'
	String get addAccount => 'Add account';

	/// en: 'Add $store account'
	String addAccountTitle({required Object store}) => 'Add ${store} account';

	/// en: 'Default'
	String get defaultAccount => 'Default';

	/// en: 'Server DepotDownloader is not configured'
	String get steamDepotUnavailable => 'Server DepotDownloader is not configured';

	/// en: 'Add a Steam username to enable depot downloads'
	String get steamUsernameRequired => 'Add a Steam username to enable depot downloads';

	/// en: 'Server DLsite worker is not configured'
	String get dlsiteWorkerUnavailable => 'Server DLsite worker is not configured';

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

	/// en: '$total capacity · $free free'
	String storageCapacity({required Object total, required Object free}) => '${total} capacity · ${free} free';

	/// en: '$size staged · $free free'
	String storageInboxUsage({required Object size, required Object free}) => '${size} staged · ${free} free';

	/// en: 'Import Playnite Matches'
	String get importMatches => 'Import Playnite Matches';

	/// en: 'Playnite JSON matches'
	String get playniteMatchesLabel => 'Playnite JSON matches';

	/// en: '[{"folder":"JP/Title","vndbId":"v42"}]'
	String get playniteMatchesHint => '[{"folder":"JP/Title","vndbId":"v42"}]';

	/// en: 'Enter a JSON array of {"folder", "vndbId"} entries.'
	String get invalidMatches => 'Enter a JSON array of {"folder", "vndbId"} entries.';

	/// en: 'Imported $count matches.'
	String matchesImported({required Object count}) => 'Imported ${count} matches.';

	/// en: 'Streaming Hosts'
	String get streamingHosts => 'Streaming Hosts';

	/// en: 'Provisioned through the server configuration.'
	String get streamingHostsSubtitle => 'Provisioned through the server configuration.';

	/// en: 'No hosts registered.'
	String get noHostsRegistered => 'No hosts registered.';

	/// en: 'Active Sessions'
	String get activeSessions => 'Active Sessions';

	/// en: 'No open sessions.'
	String get noOpenSessions => 'No open sessions.';

	/// en: 'Stop session'
	String get stopSession => 'Stop session';

	/// en: 'Detach'
	String get detachShort => 'Detach';

	/// en: 'Detach controller'
	String get detachController => 'Detach controller';

	/// en: 'The game will close. Unsaved progress may be lost.'
	String get stopSessionWarning => 'The game will close. Unsaved progress may be lost.';

	/// en: 'The controller will lose access.'
	String get detachWarning => 'The controller will lose access.';

	/// en: 'Session updated.'
	String get sessionUpdated => 'Session updated.';

	/// en: 'Only enable permissions this device needs. Revoking a key removes its access.'
	String get apiKeysSubtitle => 'Only enable permissions this device needs. Revoking a key removes its access.';

	/// en: 'Create key'
	String get newKey => 'Create key';

	/// en: 'No API keys issued.'
	String get noApiKeys => 'No API keys issued.';

	/// en: 'Revoke'
	String get revoke => 'Revoke';

	/// en: 'Revoke key'
	String get revokeTitle => 'Revoke key';

	/// en: 'Revoke access for $name? This cannot be undone.'
	String revokeWarning({required Object name}) => 'Revoke access for ${name}? This cannot be undone.';

	/// en: 'Save your key'
	String get saveKey => 'Save your key';

	/// en: 'Device or integration name'
	String get keyNameLabel => 'Device or integration name';

	/// en: 'Store this credential securely. It will disappear when you close this window.'
	String get keySecretHelp => 'Store this credential securely. It will disappear when you close this window.';

	/// en: 'Copy to clipboard'
	String get copyToClipboard => 'Copy to clipboard';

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

/// The flat map containing all translations for locale <en>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on Translations {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'library' => 'Library',
			'installed' => 'Installed',
			'downloads' => 'Downloads',
			'settings' => 'Settings',
			'changeServer' => 'Change server address',
			'changeServerHelp' => 'Saved after a successful connection.',
			'search' => 'Search titles, tags and characters',
			'play' => 'Play',
			'stream' => 'Stream',
			'resume' => 'Resume',
			'install' => 'Install',
			'stop' => 'Stop',
			'saves' => 'Saves',
			'patches' => 'Patches',
			'connect' => 'Connect',
			'disconnect' => 'Disconnect',
			'cancel' => 'Cancel',
			'close' => 'Close',
			'back' => 'Back',
			'refresh' => 'Refresh',
			'retry' => 'Retry',
			'downloaded' => 'Available offline',
			'details' => 'Details',
			'error' => 'Operation failed. Check your connection, permissions and available space.',
			'conflict' => 'Saves differ. Open Saves to choose which version to keep.',
			'profileRequired' => 'Enter a profile and access token, or open offline.',
			'invalidServer' => 'Use an HTTPS server address without query parameters.',
			'welcomeHeading' => 'Your visual novel\nlibrary',
			'welcomeBody' => 'Install on this device or stream from your host.',
			'openLibrary' => 'Open a library',
			'serverAddress' => 'Server address',
			'profileName' => 'Local profile',
			'profileHelp' => 'Use a separate profile for each account.',
			'accessToken' => 'Access token',
			'tokenHelp' => 'Kept in memory for this session.',
			'openOffline' => 'Open offline',
			'passphrase' => 'Passphrase',
			'asciiMinimum' => 'At least 12 printable ASCII characters',
			'lengthMinimum' => 'At least 12 characters',
			'openFailure' => 'Unable to open library.',
			'connected' => 'Connected',
			'offline' => 'Offline',
			'openSteam' => 'Open installed Steam games',
			'searchSteam' => 'Search installed Steam games',
			'noSteam' => 'No installed Steam games found.',
			'carousel' => 'Carousel',
			'gridView' => 'Grid',
			'refreshFailed' => 'Refresh failed. Showing the last synced library.',
			'offlineLibrary' => 'Offline · Showing downloaded library data',
			'syncingLibrary' => 'Syncing library…',
			'noMatches' => 'No matches',
			'nothingInstalled' => 'No games installed on this device.',
			'emptyLibrary' => 'Your library is empty.',
			'tags' => 'Tags',
			'contentTags' => 'Show content tags',
			'editions' => 'Editions',
			'publishers' => 'Publishers',
			'screenshots' => 'Screenshots',
			'characters' => 'Characters',
			'releases' => 'Releases & patches',
			'relations' => 'Related titles',
			'links' => 'Links',
			'spoilerHidden' => '[Spoiler hidden]',
			'metadataMissing' => 'Metadata unavailable',
			'addedToDownloads' => 'Added to downloads.',
			'originalBuild' => 'Original build',
			'rollback' => 'Roll back',
			'rollbackPrompt' => 'Return to the previous installation?',
			'saveLocations' => 'Save locations',
			'manifestHelp' => 'Optional. Enter a trusted local Ludusavi manifest and its exact game name to replace automatic discovery.',
			'manifestPath' => 'Absolute manifest path',
			'manifestTitle' => 'Game name in manifest',
			'discoverSaves' => 'Use automatic discovery',
			'extraSaveFolders' => 'Additional save folders',
			'extraSaveHelp' => 'One folder per line, relative to the game executable. Include only dedicated save folders, such as UserData/Slots.',
			'syncRegistry' => 'Include named Windows registry values',
			'registryHelp' => 'Requires a matching save key in the manifest. Enter one approved value per line, such as HKEY_CURRENT_USER/Software/Studio/Game/Progress. Never include account details.',
			'registryValues' => 'Registry values',
			'reviewSaves' => 'Review locations',
			'confirmSaves' => 'Save locations for this game',
			'reviewSaveHelp' => 'These files and values may be uploaded. Restoring a version can replace or remove local files in the selected locations.',
			'automaticSaves' => 'Automatic discovery',
			'invalidSaveFolder' => 'Check the extra folders. Use distinct game-relative paths without links or parent directories.',
			'invalidManifest' => 'Check the local manifest, exact title and compatible save rules.',
			'invalidRegistry' => 'Check the registry keys and value names. Only approved game values are allowed.',
			'reviewManifestAgain' => 'Save rules need review. Open Save locations and confirm the current manifest.',
			'rulesSaved' => 'Save locations updated.',
			'discoveryRestored' => 'Automatic save discovery restored.',
			'keepAndUpload' => 'Keep local version and upload',
			'keepLocal' => 'Keep local',
			'restoreSaves' => 'Restore saves',
			'uploadPrompt' => 'Make local saves the current version for other devices?',
			'restorePrompt' => 'Replace local saves with this version and make it current on the server?',
			'savesSynced' => 'Saves synchronized.',
			'noHosts' => 'No available hosts. Check host status and access.',
			'stopPrompt' => 'Close the hosted game? Unsaved progress may be lost.',
			'streamLost' => 'Stream disconnected. Choose Stream to reconnect.',
			'repair' => 'Update or repair',
			'detach' => 'Disconnect and keep playing later',
			'noDownloads' => 'No pending downloads',
			'baseGame' => 'Base game',
			'pausedAfterError' => 'Paused after an error',
			'saveRecoveryRequired' => 'A save restore was interrupted. Recover the previous saves before syncing or updating this game.',
			'queued' => 'Queued',
			'none' => 'None',
			'mild' => 'Mild',
			'all' => 'All',
			'reduceTransparency' => 'Reduce transparency',
			'technicalTags' => 'Show technical tags',
			'sexualTags' => 'Show sexual tags',
			'spoilers' => 'Spoilers',
			'sexualImages' => 'Sexual imagery',
			'violentImages' => 'Violent imagery',
			'remotePlay' => 'Remote play',
			'preferWebRtc' => 'Use WebRTC instead of WebSockets',
			'highFrameRate' => 'Request 60 fps instead of 30',
			'softwareDecode' => 'Use software decoding',
			'localPlay' => 'Local play',
			'syncAutomatically' => 'Synchronize saves on launch and exit',
			'useWine' => 'Use Wine instead of UMU',
			'japaneseLocale' => 'Japanese locale',
			'protonPath' => 'Proton directory',
			'currentSave' => 'Current · ',
			'conflictingSave' => 'Conflict · ',
			'saveFileCount' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: '${n} file', other: '${n} files', ), 
			'saveByteCount' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: '${n} byte', other: '${n} bytes', ), 
			'saveDescription' => ({required Object heading, required Object date, required Object files, required Object bytes}) => '${heading}${date}\n${files} · ${bytes}',
			'durationMinutes' => ({required Object length}) => '${length} min',
			'numberedScreenshot' => ({required Object number}) => 'Screenshot ${number}',
			'sessionSuspended' => 'Suspended',
			'sessionRunning' => 'Playing now',
			'sessionWaiting' => 'Awaiting connection',
			'sessionClosing' => 'Closing session…',
			'sessionInUse' => 'Another session may still be open. Close it and retry before sharing this device.',
			'sessionCleanupFailed' => 'Could not close the session. Files may still be accessible. Close any programs using them, then retry before sharing this device.',
			'takeOver' => 'Take over',
			'takeOverPrompt' => ({required Object host}) => 'Connecting to ${host} will replace the current connection. Continue?',
			'sessionChanged' => 'The session has changed. Open Stream to check the host.',
			'allGames' => 'All Games',
			'server' => 'Server',
			'stores' => 'Stores',
			'connectServer' => 'Connect Server',
			'notConnected' => 'Not connected to a server',
			'connectForDownloads' => 'Connect to a server to install and manage downloads.',
			'addGame' => 'Add Game',
			'admin' => 'Admin',
			'player' => 'Player',
			'theme' => 'Theme',
			'themeDark' => 'Dark',
			'themeLight' => 'Light',
			'themeSystem' => 'System',
			'signInWith' => ({required Object provider}) => 'Sign in with ${provider}',
			'signInWithBrowser' => 'Sign in with Browser (SSO)',
			'useUsernamePassword' => 'Use username & password',
			'username' => 'Username',
			'password' => 'Password',
			'signIn' => 'Sign in',
			'createAdminAccount' => 'Create administrator account',
			'passwordMinimum' => 'At least 12 characters',
			'externalProxyNotice' => 'This server uses an external sign-in proxy. Complete authentication through your proxy and retry.',
			'pairingCodePrompt' => 'Enter the code shown in your browser:',
			'pairingApproveDevice' => 'Approve device',
			'pairingDeviceHeading' => 'Approve Device Pairing',
			'pairingHandoffHeading' => 'Device Sign-In Code',
			'pairingHandoffBody' => ({required Object device, required Object seconds}) => 'Approve "${device}" to generate a one-time pairing code valid for ${seconds} seconds.',
			'pairingGenerateCode' => 'Approve & Generate Code',
			'pairingUserCodeLabel' => 'Pairing code',
			'pairingVerifyCode' => 'Verify Code',
			'pairingOpenBrowser' => 'Open Browser Again',
			'pairingWaiting' => 'Waiting for browser approval…',
			'pairingApprove' => 'Approve',
			'pairingDeny' => 'Deny',
			'pairingApproved' => 'Device approved. You can close this tab.',
			'pairingDenied' => 'Device pairing denied.',
			'pairingExpired' => 'Pairing session expired. Start again.',
			'pairingFailed' => 'Could not complete pairing.',
			'authOidcDenied' => 'Sign-in was cancelled or denied.',
			'authOidcForbidden' => 'Your account does not have access to this server.',
			'authOidcFailed' => 'Single sign-on failed. Please try again.',
			'authLoginFailed' => 'Invalid username or password.',
			'authSetupFailed' => 'Could not create the administrator account.',
			'authStatusFailed' => 'Could not reach the authentication service.',
			'authServerRequired' => 'Enter a valid HTTPS server address (or loopback HTTP).',
			'vaultServerHelp' => 'Used in memory for sign-in only. Never saved outside the vault.',
			'allAccounts' => 'All Accounts',
			'showHidden' => 'Show Hidden',
			'downloadToServer' => 'Download to Server',
			'hideItem' => 'Hide',
			'unhideItem' => 'Unhide',
			'hidden' => 'Hidden',
			'storeEmpty' => 'No titles found in this store.',
			'storeQueued' => 'Queued download on server.',
			'storeSyncFailed' => 'Could not sync store catalog.',
			'editGame' => 'Edit Game',
			'removeGame' => 'Remove Game',
			'removeGamePrompt' => ({required Object title}) => 'Remove "${title}" from your shelf? Files on disk will not be deleted.',
			'gameTitle' => 'Game title',
			'gameFolder' => 'Game folder path',
			'gameExecutable' => 'Executable path',
			'detectedExecutables' => 'Detected executables',
			'coverImagePath' => 'Cover image path (optional)',
			'steamAppIdOptional' => 'Steam App ID (optional)',
			'openFolder' => 'Open Folder',
			'save' => 'Save',
			'remove' => 'Remove',
			'folderRequired' => 'Enter a game title, folder path, and executable.',
			'folderMissing' => 'Game folder not found on this device.',
			'executableMissing' => 'Executable not found inside the game folder.',
			'vndbMatch' => 'VNDB Match',
			'changeCover' => 'Change Cover',
			'editTitle' => 'Edit Title',
			'artworkCoverSlot' => 'Cover (600×900)',
			'artworkHeroSlot' => 'Hero',
			'chooseMatch' => 'Choose match',
			'reviewCover' => 'Review Artwork',
			'saveCover' => 'Save Artwork',
			'removeCover' => 'Remove Artwork',
			'removeCoverPrompt' => 'Remove the reviewed artwork for this slot?',
			'coverUnavailable' => 'Artwork unavailable or failed validation.',
			'coverConflictHint' => 'Another administrator may have updated this artwork. Refresh and review again.',
			'coverPosition' => ({required Object current, required Object total}) => '${current} of ${total}',
			'reviewRatings' => 'Confirm ratings for this image',
			'sexualRating' => 'Sexual',
			'violenceRating' => 'Violence',
			'titleOverrideSaved' => 'Title updated.',
			'matchSaved' => 'VNDB match saved.',
			'noPatches' => 'No patches available.',
			'composeBuild' => 'Apply Patch',
			'composePrompt' => ({required Object patch, required Object title}) => 'Build "${patch}" for "${title}"?',
			'buildComposed' => 'Patch build prepared.',
			'searchTitle' => 'Search title',
			'missingRecord' => 'Record not found.',
			'artworkCount' => ({required Object count}) => '${count} images',
			'previousPage' => 'Previous',
			'nextPage' => 'Next',
			'pageNumber' => ({required Object page}) => 'Page ${page}',
			'steam' => 'Steam',
			'steamDiscovery' => 'Steam Games',
			'confirm' => 'Confirm',
			'valueRequired' => 'A value is required.',
			'unknownSize' => 'Unknown',
			'adminError' => 'The server could not complete this request. Check your connection and permissions.',
			'adminExpired' => 'Sign in again to continue.',
			'adminForbidden' => 'This account or browser origin does not have access.',
			'adminTooManyRequests' => 'Too many requests. Wait before retrying.',
			'adminUnavailable' => 'Browser access is unavailable. Check the server configuration.',
			'adminBadRequest' => 'Check the entered values and try again.',
			'staleExtensionReview' => 'The extension or its credential changed. Review the current installation before trying again.',
			'downloadSteamSessionRequired' => 'Steam depot session expired or not signed in. Run the one-time QR sign-in on the server.',
			'downloadSteamAppUnavailable' => 'Steam app is unavailable for this account or selected operating system.',
			'downloadStoreSessionExpired' => 'Store sign-in expired or was rejected. Reconnect this account in Settings.',
			'downloadTwoFactorInvalid' => 'Verification code was rejected. Check the code and try again.',
			'downloadTwoFactorExpired' => 'Verification expired or reached the attempt limit. Start sign-in again.',
			'downloadDlsiteChallengeRequired' => 'DLsite requested a browser verification challenge. Automatic sign-in is paused until the challenge clears.',
			'downloadContentDenied' => 'Blocked by this server\'s content policy.',
			'downloadQuotaExceeded' => 'Download exceeded the configured file or size limit.',
			'downloadTimeout' => 'Download timed out before completing.',
			'downloadFailed' => 'Download failed.',
			'downloadPhaseQueued' => 'Queued',
			'downloadPhaseDownloading' => 'Downloading',
			'downloadPhasePacking' => 'Packing archive',
			'downloadPhaseVerifying' => 'Verifying',
			'downloadPhaseImporting' => 'Importing',
			'downloadPhaseCancelling' => 'Cancelling',
			'downloadPartProgress' => ({required Object part, required Object parts}) => 'Part ${part}/${parts}',
			'downloadBytesProgress' => ({required Object downloaded, required Object total}) => '${downloaded} / ${total}',
			'downloadPercent' => ({required Object percent}) => '${percent}%',
			'downloadingToServer' => 'Downloading…',
			'thisDevice' => 'This Device',
			'downloadsUnavailableTitle' => 'No downloads available here',
			'downloadsUnavailableBody' => 'Device transfers are available on desktop apps. Server store downloads require administrator access.',
			'serverStoreDownloads' => 'Server Store Downloads',
			'needsAttention' => 'Needs Attention',
			'scanLibrary' => 'Scan Library',
			'libraryScanned' => ({required Object count}) => 'Library scanned (${count} items).',
			'installAsGame' => 'Install as Game',
			'applyPatch' => 'Apply Patch',
			'verify' => 'Verify',
			'delete' => 'Delete',
			'noServerDownloads' => 'No server store downloads recorded.',
			'noAttentionItems' => 'No items need attention.',
			'inboxUnavailable' => 'Configure STORE_INBOX on the server to stage store downloads.',
			'inboxSummary' => ({required Object count, required Object size, required Object free}) => '${count} staged · ${size} used · ${free} free',
			'attentionDestinationExists' => 'Folder already exists',
			'attentionPatchOrNonGame' => 'Patch or non-game archive',
			'attentionImportFailed' => 'Automatic import failed',
			'checksumVerified' => 'The file matches its original SHA-256 checksum.',
			'checksumDamaged' => 'The checksum changed. Keep this file out of the library.',
			'removeStagedTitle' => 'Delete staged file',
			'removeStagedWarning' => ({required Object size}) => 'Permanently delete this ${size} download from the server inbox? The library will stay unchanged.',
			'stagedRemoved' => 'Staged file deleted.',
			'stagedDeletionFailed' => 'Deletion failed.',
			'promoteGameHelp' => ({required Object target}) => 'Verify the SHA-256 checksum, unpack safely, and place the files in managed/${target}. Existing folders are never overwritten.',
			'promotePatchHelp' => 'Verify the SHA-256 checksum, unpack safely, and place the files as a patch folder for the chosen library entry ID.',
			'targetFolder' => 'Target folder name',
			'entryId' => 'Library entry ID',
			'invalidTargetName' => 'Enter a simple folder name without slashes or reserved characters.',
			'invalidEntryId' => 'Enter a positive numeric library entry ID.',
			'stagedPromoted' => 'Staged archive promoted into the library.',
			'cancelDownload' => 'Cancel download',
			'retryDownload' => 'Retry download',
			'cancelDownloadWarning' => 'Stop this transfer? A file that finished verification may already be in the inbox.',
			'retryDownloadWarning' => 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.',
			'sha256Prefix' => ({required Object hash}) => 'SHA-256 ${hash}',
			'general' => 'General',
			'appearance' => 'Appearance',
			'contentAndSpoilers' => 'Content & Spoilers',
			'runner' => 'Runner',
			'serverAdmin' => 'Server (Admin)',
			'connectedStores' => 'Connected Stores',
			'extensionsAndMetadata' => 'Extensions & Metadata',
			'storage' => 'Storage',
			'hostsAndSessions' => 'Hosts & Sessions',
			'devicesAndApiKeys' => 'Devices & API Keys',
			'signOut' => 'Sign Out',
			'steamLibrary' => 'Steam Library',
			'changePassword' => 'Change Password',
			'setFallbackPassword' => 'Set Fallback Admin Password',
			'currentPassword' => 'Current password',
			'newPassword' => 'New password',
			'passwordUpdated' => 'Password updated.',
			'passwordUpdateFailed' => 'Could not update password. Check your entries and try again.',
			'passwordDescription' => 'Update your account password (minimum 12 characters).',
			'fallbackPasswordDescription' => 'Set or rotate the emergency password for username/password sign-in.',
			'noStoresInstalled' => 'Install a store extension to connect an account.',
			'extEnabled' => 'Enabled',
			'extDisabled' => 'Disabled',
			'extDisable' => 'Disable',
			'extEnable' => 'Enable',
			'extRemoveTitle' => 'Remove extension',
			'extRemoveWarning' => ({required Object id, required Object version, required Object repository}) => 'Remove ${id} ${version} from this server? This also deletes its saved credential and cached purchases.\n\nRepository · ${repository}',
			'repositories' => 'Repositories',
			'repositoriesSubtitle' => 'Built-in and third-party HTTPS extension sources (index.json).',
			'addRepository' => 'Add repository',
			'addRepositoryHelp' => 'Enter an HTTPS URL ending in /index.json. Repositories and hosts can also be configured via EXTENSION_REPOSITORIES and EXTENSION_HOSTS on the server.',
			'repoReviewTitle' => 'Review repository',
			'repoUrlLabel' => 'Repository index.json URL',
			'repoUrlInvalid' => 'Enter an HTTPS URL ending in /index.json without query parameters or credentials.',
			'repoTrustWarning' => 'Only add repositories you have reviewed. Approved hosts are added to this server\'s allowed HTTPS hosts for extensions.',
			'repoExtensionsFound' => ({required Object count}) => 'Extensions found (${count})',
			'repoApprovedHostsTitle' => 'Approved HTTPS hosts',
			'repoNoHostsDeclared' => 'No external hosts declared.',
			'repoHostNew' => 'New',
			'repoExtraHostsLabel' => 'Additional allowed hosts (optional, e.g. download/cover CDNs)',
			'repoHostInvalid' => ({required Object host}) => 'Invalid hostname: ${host}',
			'repoTooManyHosts' => 'At most 32 hosts can be approved for one repository.',
			'repoSourceUi' => 'Added in Settings',
			'repoSourceEnv' => 'Server config',
			'repoHostsLine' => ({required Object hosts}) => 'Approved hosts · ${hosts}',
			'removeRepositoryTitle' => 'Remove repository',
			'removeRepositoryPrompt' => ({required Object url}) => 'Remove ${url} from this server? Extensions installed from it must be removed first.',
			'repoAddedNotice' => 'Repository added.',
			'repoRemovedNotice' => 'Repository removed.',
			'repoInUseError' => 'Remove extensions installed from this repository before removing it.',
			'repoAlreadyExistsError' => 'This repository is already configured.',
			'continueAction' => 'Continue',
			'noExtensionsAvailable' => 'No extensions available.',
			'extUpdate' => 'Update',
			'extDifferentSource' => 'Different source',
			'extInstallTitle' => ({required Object action}) => '${action} extension',
			'edit' => 'Edit',
			'done' => 'Done',
			'metadata' => 'Metadata',
			'extensions' => 'Extensions',
			'storageAndHosts' => 'Storage & Hosts',
			'security' => 'Security',
			'signInSection' => 'Sign-in',
			'extInstalledTab' => 'Installed',
			'extBrowseTab' => 'Browse',
			'extUpdateAll' => 'Update all',
			'extUpdateAvailable' => 'available',
			'extVersionAvailable' => ({required Object version}) => 'Update ${version} available',
			'extUpdateAvailableDot' => 'Extension updates available',
			'extUpdatePartialNotice' => ({required Object updated, required Object failed}) => 'Updated ${updated}. Failed: ${failed}',
			'extUpdateAllTitle' => ({required Object count}) => 'Update ${count} extensions',
			'extUpdatedNotice' => ({required Object count}) => 'Updated ${count} extensions.',
			'scopeRead' => 'Read',
			'scopeDownload' => 'Download',
			'scopeSaves' => 'Saves',
			'scopeSessions' => 'Sessions',
			'scopeHost' => 'Host',
			'extApiKeyButton' => 'API key',
			'extApiKeyConnected' => 'API key connected',
			'extBrowseStores' => 'Browse stores',
			'repoBuiltIn' => 'Built-in',
			'repoBuiltInSubtitle' => 'Included with server',
			'repoAllSources' => 'All repositories',
			'repoExtensionCount' => ({required Object count}) => '${count} extensions',
			'setPasswordAction' => 'Set password…',
			'changePasswordAction' => 'Change password…',
			'storesTabSubtitle' => 'Connected accounts for installed store extensions.',
			'storeAccountCount' => ({required Object count}) => '${count} accounts',
			'extTrustPrompt' => ({required Object id, required Object version, required Object url}) => 'Trust ${id} ${version} from ${url}? The server will run this extension.',
			'extNetworkAccess' => ({required Object hosts}) => 'Network access · ${hosts}',
			'extCredentialDestination' => ({required Object host}) => 'Credential destination · ${host}',
			'jsonImportOnly' => 'JSON import only',
			'extRepositoryLine' => ({required Object repository}) => 'Repository · ${repository}',
			'extSha256Block' => ({required Object digest}) => 'SHA-256\n${digest}',
			'extInstalledNotice' => ({required Object id}) => '${id} installed.',
			'extMissingReview' => 'Missing review information.',
			'clearCredential' => 'Clear credential',
			'extDisconnectPrompt' => ({required Object id, required Object description}) => 'Disconnect ${id}?\n\n${description}',
			'extConnectTitle' => ({required Object id}) => 'Connect ${id}',
			'metadataExport' => 'Metadata export (JSON)',
			'purchaseExport' => 'Purchase export (JSON)',
			'importMetadata' => 'Import metadata',
			'replaceMetadata' => 'Replace metadata',
			'importPurchases' => 'Import purchases',
			'replacePurchases' => 'Replace purchases',
			'replaceCredential' => 'Replace credential',
			'invalidCredential' => 'Check the credential and approved download hosts.',
			'noCredential' => 'No credential saved',
			'addAccount' => 'Add account',
			'addAccountTitle' => ({required Object store}) => 'Add ${store} account',
			'defaultAccount' => 'Default',
			'steamDepotUnavailable' => 'Server DepotDownloader is not configured',
			'steamUsernameRequired' => 'Add a Steam username to enable depot downloads',
			'dlsiteWorkerUnavailable' => 'Server DLsite worker is not configured',
			'steamHelp' => 'Add a Steam login username to enable DepotDownloader transfers. Never enter a Steam password; sign in once on the server with QR.',
			'steamApiKeyHelp' => 'Find your 17-digit SteamID64 on Steam Account Details, then register a Steam Web API key (any domain label works).',
			'steamApiKeyLink' => 'Get Steam Web API key',
			'steamAccountDetailsLink' => 'Find SteamID64',
			'steamSessionPath' => ({required Object path}) => 'Server session directory · ${path}',
			'steamKeepCredentialsHelp' => 'Leave SteamID64 and Web API key blank to keep the saved credentials while updating username, OS, or private App IDs.',
			'steamCredentialsPairRequired' => 'Enter both SteamID64 and Web API key, or leave both blank to keep existing values.',
			'steamIdLabel' => 'SteamID64',
			'steamIdInvalid' => 'Enter a 17-digit SteamID64.',
			'steamApiKeyLabel' => 'Steam Web API key',
			'steamApiKeyInvalid' => 'Enter a valid alphanumeric Web API key.',
			'steamUsernameLabel' => 'Steam login username (optional, for depot downloads)',
			'steamUsernameInvalid' => 'Use letters, numbers, underscores, dots, or hyphens (cannot start with -).',
			'steamPrivateAppIdsLabel' => 'Private / hidden App IDs (optional, one per line or comma-separated)',
			'steamPrivateAppIdsInvalid' => 'Enter up to 100 unique numeric Steam App IDs.',
			'steamOsLabel' => 'Depot OS',
			'steamOsWindows' => 'Windows (default)',
			'steamOsLinux' => 'Linux',
			'steamOsMacos' => 'macOS',
			'accountLabelField' => 'Account label',
			'accountIdField' => 'Account ID',
			'accountIdInvalid' => 'Use 1–32 lowercase letters, numbers, or hyphens (cannot start with -).',
			'accountIdTaken' => 'This account ID is already in use.',
			'accountLabelInvalid' => 'Enter at most 64 characters without control characters.',
			'removeAccount' => 'Remove account',
			'removeAccountPrompt' => ({required Object account, required Object id, required Object description}) => 'Remove account ${account} from ${id}? This deletes its saved credential, cached purchases, and any isolated Steam session directory.\n\n${description}',
			'vndbCredentialLabel' => 'VNDB API token',
			'vndbCredentialHelp' => 'Optional — public search, details, and tag dumps work without a token. To authenticate requests, sign in to VNDB, open My Profile → Applications, and create an API token.',
			'vndbApiTokensLink' => 'Create VNDB API token',
			'steamGridDbCredentialLabel' => 'SteamGridDB API key',
			'steamGridDbCredentialHelp' => 'Sign in to SteamGridDB, open Preferences → API, and generate an API key for cover lookups.',
			'steamGridDbApiKeyLink' => 'Open SteamGridDB API settings',
			'erogamescapeExportHelp' => 'Paste a JSON array of authorized game records (required fields: id and gamename).',
			'erogamescapeSchemaLink' => 'View ErogameScape table fields',
			'itchApiKeysLink' => 'Create itch.io API key',
			'itchGogCredentialLabel' => 'API key or purchase JSON',
			'bearerCredentialLabel' => 'Bearer token',
			'authMethodOAuth' => 'OAuth sign-in',
			'authMethodLogin' => 'Account login',
			'authMethodApiKey' => 'API key',
			'authMethodPurchaseExport' => 'Purchase JSON',
			'oauthStartButton' => 'Start sign-in',
			'oauthStarting' => 'Preparing sign-in link…',
			'oauthStartFailed' => 'Could not start OAuth sign-in. Check server configuration.',
			'oauthInstructions' => 'Open the sign-in URL in your browser, approve access, then paste the authorization code (or full redirect URL) below.',
			'oauthCopyUrl' => 'Copy link',
			'oauthOpenUrl' => 'Open link',
			'oauthCopied' => 'Sign-in URL copied.',
			'oauthCodeLabel' => 'Authorization code or redirect URL',
			'jastEmailLabel' => 'JAST Store email',
			'dlsiteLoginIdLabel' => 'DLsite login ID',
			'storePasswordLabel' => 'Password',
			'jastPasswordOptionalLabel' => 'Password (optional — leave blank for email sign-in link)',
			'storeLoginHelp' => 'Stored encrypted on the server to automatically refresh your session when it expires.',
			'jastLoginHelp' => 'Signs in with an email sign-in link (pairing number), or enter your email and password if your account uses an authenticator code.',
			'twoFactorTitle' => ({required Object store}) => 'Verify ${store} sign-in',
			'twoFactorEmailHelp' => 'Enter the verification code sent to your email address.',
			'twoFactorAppHelp' => 'Enter the verification code from your authenticator app or a recovery code.',
			'twoFactorCodeLabel' => 'Verification code',
			'twoFactorVerify' => 'Verify',
			'magicLinkTitle' => ({required Object store}) => 'Approve ${store} sign-in',
			'magicLinkHelp' => 'Open the sign-in link sent to your email and confirm this pairing number:',
			'magicLinkConfirm' => 'I\'ve approved the link',
			'magicLinkPending' => 'Waiting for approval. Open the email link, confirm the pairing number, then try again.',
			'gogOAuthHelp' => 'Signs in with GOG\'s official OAuth flow. Only a refresh token is stored; no password is saved.',
			'itchOAuthHelp' => 'Use a permanent API key from Account Settings → Developer → API keys (profile:owned, game:view:uploads), or official OAuth2 PKCE sign-in.',
			'itchApiKeyHelp' => 'Create a permanent API key under Account Settings → Developer → API keys (profile:owned, game:view:uploads).',
			'storageCapacity' => ({required Object total, required Object free}) => '${total} capacity · ${free} free',
			'storageInboxUsage' => ({required Object size, required Object free}) => '${size} staged · ${free} free',
			'importMatches' => 'Import Playnite Matches',
			'playniteMatchesLabel' => 'Playnite JSON matches',
			'playniteMatchesHint' => '[{"folder":"JP/Title","vndbId":"v42"}]',
			'invalidMatches' => 'Enter a JSON array of {"folder", "vndbId"} entries.',
			'matchesImported' => ({required Object count}) => 'Imported ${count} matches.',
			'streamingHosts' => 'Streaming Hosts',
			'streamingHostsSubtitle' => 'Provisioned through the server configuration.',
			'noHostsRegistered' => 'No hosts registered.',
			'activeSessions' => 'Active Sessions',
			'noOpenSessions' => 'No open sessions.',
			'stopSession' => 'Stop session',
			'detachShort' => 'Detach',
			'detachController' => 'Detach controller',
			'stopSessionWarning' => 'The game will close. Unsaved progress may be lost.',
			'detachWarning' => 'The controller will lose access.',
			'sessionUpdated' => 'Session updated.',
			'apiKeysSubtitle' => 'Only enable permissions this device needs. Revoking a key removes its access.',
			'newKey' => 'Create key',
			'noApiKeys' => 'No API keys issued.',
			'revoke' => 'Revoke',
			'revokeTitle' => 'Revoke key',
			'revokeWarning' => ({required Object name}) => 'Revoke access for ${name}? This cannot be undone.',
			'saveKey' => 'Save your key',
			'keyNameLabel' => 'Device or integration name',
			'keySecretHelp' => 'Store this credential securely. It will disappear when you close this window.',
			_ => null,
		} ?? switch (path) {
			'copyToClipboard' => 'Copy to clipboard',
			'copied' => 'Copied',
			'permRead' => 'Browse titles',
			'permDownload' => 'Download files',
			'permSaves' => 'Manage saves',
			'permSessions' => 'Control sessions',
			'permAdmin' => 'Administer server (all user permissions)',
			'permHost' => 'Run streaming host (exclusive)',
			_ => null,
		};
	}
}
