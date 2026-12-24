///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:slang/generated.dart';
import 'strings.g.dart';

// Path: <root>
class TranslationsJa with BaseTranslations<AppLocale, Translations> implements Translations {
	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	TranslationsJa({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.ja,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  ) {
		_meta.setFlatMapFunction(_flatMapFunction);
	}

	/// Metadata for the translations of <ja>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	/// Access flat map
	@override dynamic operator[](String key) => _meta.getTranslation(key);

	late final TranslationsJa _root = this; // ignore: unused_field

	@override
	TranslationsJa $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => TranslationsJa(meta: meta ?? this.$meta);

	// Translations
	@override String get library => 'ライブラリ';
	@override String get installed => 'インストール済み';
	@override String get downloads => 'ダウンロード';
	@override String get settings => '設定';
	@override String get search => 'タイトル・タグ・キャラクターを検索';
	@override String get play => 'プレイ';
	@override String get stream => 'ストリーミング';
	@override String get resume => '再開';
	@override String get install => 'インストール';
	@override String get stop => '停止';
	@override String get updates => '更新を確認';
	@override String get saves => 'セーブデータ';
	@override String get patches => 'パッチ';
	@override String get connect => '接続';
	@override String get disconnect => '切断';
	@override String get cancel => 'キャンセル';
	@override String get close => '閉じる';
	@override String get back => '戻る';
	@override String get refresh => '更新';
	@override String get retry => '再試行';
	@override String get downloaded => 'オフラインで利用可能';
	@override String get details => '詳細';
	@override String get copy => 'コピー';
	@override String get error => '処理に失敗しました。接続、権限、空き容量をご確認ください。';
	@override String get conflict => 'セーブデータが異なります。保存するバージョンを選んでください。';
}

/// The flat map containing all translations for locale <ja>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on TranslationsJa {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'library' => 'ライブラリ',
			'installed' => 'インストール済み',
			'downloads' => 'ダウンロード',
			'settings' => '設定',
			'search' => 'タイトル・タグ・キャラクターを検索',
			'play' => 'プレイ',
			'stream' => 'ストリーミング',
			'resume' => '再開',
			'install' => 'インストール',
			'stop' => '停止',
			'updates' => '更新を確認',
			'saves' => 'セーブデータ',
			'patches' => 'パッチ',
			'connect' => '接続',
			'disconnect' => '切断',
			'cancel' => 'キャンセル',
			'close' => '閉じる',
			'back' => '戻る',
			'refresh' => '更新',
			'retry' => '再試行',
			'downloaded' => 'オフラインで利用可能',
			'details' => '詳細',
			'copy' => 'コピー',
			'error' => '処理に失敗しました。接続、権限、空き容量をご確認ください。',
			'conflict' => 'セーブデータが異なります。保存するバージョンを選んでください。',
			_ => null,
		};
	}
}
