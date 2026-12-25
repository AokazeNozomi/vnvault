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
	late final Translations$console$en console = Translations$console$en._(_root);
}

// Path: console
class Translations$console$en {
	Translations$console$en._(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'Overview'
	String get overview => 'Overview';

	/// en: 'Library'
	String get library => 'Library';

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

	/// en: 'Image $current of $total'
	String coverPosition({required Object current, required Object total}) => 'Image ${current} of ${total}';

	/// en: 'Extensions'
	String get extensions => 'Extensions';

	/// en: 'The extension or its credential changed. Review the current installation before trying again.'
	String get staleExtensionReview => 'The extension or its credential changed. Review the current installation before trying again.';

	/// en: 'Stores'
	String get stores => 'Stores';

	/// en: 'Jobs'
	String get jobs => 'Jobs';

	/// en: 'Storage'
	String get storage => 'Storage';

	/// en: 'Store inbox'
	String get inbox => 'Store inbox';

	/// en: 'Configure STORE_INBOX on the server to stage purchases.'
	String get inboxUnavailable => 'Configure STORE_INBOX on the server to stage purchases.';

	/// en: 'There are no staged downloads on this page.'
	String get inboxEmpty => 'There are no staged downloads on this page.';

	/// en: 'Only completed store downloads appear here. Moving a file into the library puts it outside the inbox.'
	String get inboxHelp => 'Only completed store downloads appear here. Moving a file into the library puts it outside the inbox.';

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

	/// en: 'Catalog only'
	String get catalogOnly => 'Catalog only';

	/// en: 'View uploads'
	String get uploads => 'View uploads';

	/// en: 'Upload ID'
	String get uploadId => 'Upload ID';

	/// en: 'No uploads are available for this purchase.'
	String get noUploads => 'No uploads are available for this purchase.';

	/// en: 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.'
	String get uploadHelp => 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.';

	/// en: 'Hosts & sessions'
	String get sessions => 'Hosts & sessions';

	/// en: 'API keys'
	String get keys => 'API keys';

	/// en: 'Scan library'
	String get scan => 'Scan library';

	/// en: 'Sign out'
	String get signOut => 'Sign out';

	/// en: 'Sign in'
	String get signIn => 'Sign in';

	/// en: 'Refresh'
	String get refresh => 'Refresh';

	/// en: 'Try again'
	String get retry => 'Try again';

	/// en: 'Close'
	String get close => 'Close';

	/// en: 'Cancel'
	String get cancel => 'Cancel';

	/// en: 'Username'
	String get username => 'Username';

	/// en: 'Password'
	String get password => 'Password';

	/// en: 'Create administrator'
	String get create => 'Create administrator';

	/// en: 'Create key'
	String get newKey => 'Create key';

	/// en: 'The server could not complete this request. Check your connection and permissions.'
	String get error => 'The server could not complete this request. Check your connection and permissions.';

	/// en: 'Sign in again to continue.'
	String get expired => 'Sign in again to continue.';

	/// en: 'No results'
	String get empty => 'No results';

	/// en: 'Confirm'
	String get confirm => 'Confirm';

	/// en: 'Match VNDB'
	String get vndb => 'Match VNDB';

	/// en: 'Look up'
	String get lookup => 'Look up';

	/// en: 'Search VNDB'
	String get findVndb => 'Search VNDB';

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

	/// en: 'Import metadata'
	String get importMetadata => 'Import metadata';

	/// en: 'Replace metadata'
	String get replaceMetadata => 'Replace metadata';

	/// en: 'Metadata export (JSON)'
	String get metadataExport => 'Metadata export (JSON)';

	/// en: 'Artwork results · $count'
	String artworkCount({required Object count}) => 'Artwork results · ${count}';

	/// en: 'Edit title'
	String get edit => 'Edit title';

	/// en: 'Patches'
	String get patch => 'Patches';

	/// en: 'Import matches'
	String get importMatches => 'Import matches';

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

	/// en: 'Previous page'
	String get previousPage => 'Previous page';

	/// en: 'Next page'
	String get nextPage => 'Next page';

	/// en: 'Page $page'
	String pageNumber({required Object page}) => 'Page ${page}';
}

/// The flat map containing all translations for locale <en>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on Translations {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'console.overview' => 'Overview',
			'console.library' => 'Library',
			'console.chooseCover' => 'Choose SteamGridDB cover',
			'console.reviewCover' => 'Review cover',
			'console.refreshCover' => 'Refresh cover',
			'console.removeCover' => 'Remove cover',
			'console.removeCoverPrompt' => 'Remove this selection and return to the provider’s cover?',
			'console.reviewRatings' => 'Check the preview and rate both categories before saving. The server keeps this exact image.',
			'console.sexualRating' => 'Sexual content',
			'console.violenceRating' => 'Violence',
			'console.saveCover' => 'Save cover',
			'console.coverChanged' => 'Cover updated.',
			'console.coverUnavailable' => 'This preview is unavailable or has changed. Try another image or refresh.',
			'console.coverPosition' => ({required Object current, required Object total}) => 'Image ${current} of ${total}',
			'console.extensions' => 'Extensions',
			'console.staleExtensionReview' => 'The extension or its credential changed. Review the current installation before trying again.',
			'console.stores' => 'Stores',
			'console.jobs' => 'Jobs',
			'console.storage' => 'Storage',
			'console.inbox' => 'Store inbox',
			'console.inboxUnavailable' => 'Configure STORE_INBOX on the server to stage purchases.',
			'console.inboxEmpty' => 'There are no staged downloads on this page.',
			'console.inboxHelp' => 'Only completed store downloads appear here. Moving a file into the library puts it outside the inbox.',
			'console.inboxSummary' => ({required Object count, required Object size, required Object free}) => 'Files · ${count} · ${size} staged · ${free} free',
			'console.verify' => 'Verify checksum',
			'console.verified' => 'The file matches its original SHA-256 checksum.',
			'console.damaged' => 'The checksum changed. Keep this file out of the library.',
			'console.removeStaged' => 'Delete staged file',
			'console.removeWarning' => ({required Object size}) => 'Permanently delete this ${size} download from the server inbox? The library will stay unchanged.',
			'console.removed' => 'Staged file deleted.',
			'console.promoteGame' => 'Promote to library',
			'console.promotePatch' => 'Promote as patch',
			'console.promoteGameHelp' => ({required Object target}) => 'Verify the SHA-256 checksum, unpack safely, and place the files in managed/${target}. Existing folders are never overwritten.',
			'console.promotePatchHelp' => 'Verify the SHA-256 checksum, unpack safely, and place the files as a patch folder for the chosen library entry ID.',
			'console.targetFolder' => 'Target folder name',
			'console.entryId' => 'Library entry ID',
			'console.invalidTargetName' => 'Enter a simple folder name without slashes or reserved characters.',
			'console.invalidEntryId' => 'Enter a positive numeric library entry ID.',
			'console.promoted' => 'Staged file promoted into the library.',
			'console.jobHistory' => 'Job history',
			'console.jobHelp' => 'Recent work in this server process. Refreshes every 15 seconds. Queued downloads continue after the browser closes.',
			'console.jobEmpty' => 'No jobs recorded.',
			'console.jobCancel' => 'Cancel download',
			'console.jobRetry' => 'Retry download',
			'console.cancelWarning' => 'Stop this transfer? A file that finished verification may already be in the inbox.',
			'console.retryWarning' => 'Retry this purchase against the original catalog? If the account or catalog changed, review the purchase in Stores again.',
			'console.queue' => 'Queue on server',
			'console.queueHelp' => 'Choose Download selected to keep this window open and stop on failure. Queue on server continues in Jobs while you are away and tries each file once.',
			'console.queueLimit' => 'Select up to 100 files to queue on the server.',
			'console.queued' => ({required Object count}) => 'Queued ${count} downloads. Monitor progress in Jobs.',
			'console.unknownQueue' => 'The server could not confirm the queue. Check Jobs before trying again.',
			'console.catalogOnly' => 'Catalog only',
			'console.uploads' => 'View uploads',
			'console.uploadId' => 'Upload ID',
			'console.noUploads' => 'No uploads are available for this purchase.',
			'console.uploadHelp' => 'Use the upload ID in a reviewed purchase export with its expected SHA-256 checksum.',
			'console.sessions' => 'Hosts & sessions',
			'console.keys' => 'API keys',
			'console.scan' => 'Scan library',
			'console.signOut' => 'Sign out',
			'console.signIn' => 'Sign in',
			'console.refresh' => 'Refresh',
			'console.retry' => 'Try again',
			'console.close' => 'Close',
			'console.cancel' => 'Cancel',
			'console.username' => 'Username',
			'console.password' => 'Password',
			'console.create' => 'Create administrator',
			'console.newKey' => 'Create key',
			'console.error' => 'The server could not complete this request. Check your connection and permissions.',
			'console.expired' => 'Sign in again to continue.',
			'console.empty' => 'No results',
			'console.confirm' => 'Confirm',
			'console.vndb' => 'Match VNDB',
			'console.lookup' => 'Look up',
			'console.findVndb' => 'Search VNDB',
			'console.chooseMatch' => 'Use this match',
			'console.search' => 'Search',
			'console.searchTitle' => 'Search by title',
			'console.dlsiteId' => 'DLsite product ID',
			'console.missingRecord' => 'This provider has no matching record.',
			'console.details' => 'Details',
			'console.importMetadata' => 'Import metadata',
			'console.replaceMetadata' => 'Replace metadata',
			'console.metadataExport' => 'Metadata export (JSON)',
			'console.artworkCount' => ({required Object count}) => 'Artwork results · ${count}',
			'console.edit' => 'Edit title',
			'console.patch' => 'Patches',
			'console.importMatches' => 'Import matches',
			'console.mirror' => 'Mirror purchases',
			'console.selectPage' => 'Select this page',
			'console.selected' => ({required Object count}) => 'Selected · ${count}',
			'console.review' => 'Review selection',
			'console.changeSelection' => 'Change selection',
			'console.stagingNotice' => ({required Object store}) => 'Download these files from ${store} to the server inbox, one at a time?',
			'console.startMirror' => 'Download selected',
			'console.stopAfter' => 'Stop after this file',
			'console.stopping' => 'Stopping after this file',
			'console.mirrorProgress' => ({required Object current, required Object total}) => 'Downloading ${current} of ${total}',
			'console.stagedCount' => ({required Object count}) => 'Staged in the server inbox · ${count}',
			'console.mirrorFailed' => ({required Object title}) => 'Download unconfirmed for ${title}. Check Jobs and the server inbox before retrying. No more downloads were started.',
			'console.mirrorStopped' => 'Stopped. Remaining files were skipped.',
			'console.reviewRemaining' => 'Review remaining files',
			'console.staged' => 'Staged',
			'console.unconfirmed' => 'Unconfirmed',
			'console.skipped' => 'Skipped',
			'console.catalogChanged' => 'This catalog changed. Close this window and refresh your purchases.',
			'console.previousPage' => 'Previous page',
			'console.nextPage' => 'Next page',
			'console.pageNumber' => ({required Object page}) => 'Page ${page}',
			_ => null,
		};
	}
}
