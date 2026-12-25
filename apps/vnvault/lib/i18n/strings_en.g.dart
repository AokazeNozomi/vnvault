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

	/// en: 'Check for updates'
	String get updates => 'Check for updates';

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

	/// en: 'Copy'
	String get copy => 'Copy';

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
			'updates' => 'Check for updates',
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
			'copy' => 'Copy',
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
			_ => null,
		};
	}
}
