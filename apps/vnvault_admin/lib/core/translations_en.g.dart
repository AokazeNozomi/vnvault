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
			_ => null,
		};
	}
}
