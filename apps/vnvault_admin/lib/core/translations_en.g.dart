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

	/// en: 'Extensions'
	String get extensions => 'Extensions';

	/// en: 'Stores'
	String get stores => 'Stores';

	/// en: 'Jobs'
	String get jobs => 'Jobs';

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

	/// en: 'Download these files from $store to the server inbox, one at a time? Keep this window open. A failed download stops the batch.'
	String stagingNotice({required Object store}) => 'Download these files from ${store} to the server inbox, one at a time? Keep this window open. A failed download stops the batch.';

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
			'console.extensions' => 'Extensions',
			'console.stores' => 'Stores',
			'console.jobs' => 'Jobs',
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
			'console.edit' => 'Edit title',
			'console.patch' => 'Patches',
			'console.importMatches' => 'Import matches',
			'console.mirror' => 'Mirror purchases',
			'console.selectPage' => 'Select this page',
			'console.selected' => ({required Object count}) => 'Selected · ${count}',
			'console.review' => 'Review selection',
			'console.changeSelection' => 'Change selection',
			'console.stagingNotice' => ({required Object store}) => 'Download these files from ${store} to the server inbox, one at a time? Keep this window open. A failed download stops the batch.',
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
