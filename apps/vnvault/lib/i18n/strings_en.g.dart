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
			_ => null,
		};
	}
}
