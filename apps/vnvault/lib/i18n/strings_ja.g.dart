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
	@override String get changeServer => 'サーバーアドレスを変更';
	@override String get changeServerHelp => '接続に成功すると保存されます。';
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
	@override String get profileRequired => 'プロフィールとアクセストークンを入力するか、オフラインで開いてください。';
	@override String get invalidServer => 'クエリパラメータを含まない HTTPS のサーバーアドレスを入力してください。';
	@override String get welcomeHeading => 'ビジュアルノベルの\nライブラリ';
	@override String get welcomeBody => 'この端末にインストールするか、ホストからストリーミングでプレイできます。';
	@override String get openLibrary => 'ライブラリを開く';
	@override String get serverAddress => 'サーバーアドレス';
	@override String get profileName => 'ローカルプロフィール';
	@override String get profileHelp => 'アカウントごとに別のプロフィールを使ってください。';
	@override String get accessToken => 'アクセストークン';
	@override String get tokenHelp => '接続中のみメモリに保持します。';
	@override String get openOffline => 'オフラインで開く';
	@override String get passphrase => 'パスフレーズ';
	@override String get asciiMinimum => '表示可能な ASCII 文字で12文字以上';
	@override String get lengthMinimum => '12文字以上';
	@override String get openFailure => 'ライブラリを開けませんでした。';
	@override String get connected => '接続中';
	@override String get offline => 'オフライン';
	@override String get openSteam => 'インストール済みの Steam ゲームを開く';
	@override String get searchSteam => 'インストール済みの Steam ゲームを検索';
	@override String get noSteam => 'インストール済みの Steam ゲームが見つかりません。';
	@override String get carousel => 'カルーセル';
	@override String get gridView => 'グリッド';
	@override String get refreshFailed => '更新に失敗したため、前回同期したライブラリを表示しています。';
	@override String get offlineLibrary => 'オフライン · 保存済みのライブラリ情報を表示しています';
	@override String get syncingLibrary => 'ライブラリを同期中…';
	@override String get noMatches => '該当する作品がありません';
	@override String get nothingInstalled => 'この端末にはゲームがインストールされていません。';
	@override String get emptyLibrary => 'ライブラリは空です。';
	@override String get tags => 'タグ';
	@override String get screenshots => 'スクリーンショット';
	@override String get characters => 'キャラクター';
	@override String get releases => 'リリースとパッチ';
	@override String get relations => '関連作品';
	@override String get links => 'リンク';
	@override String get spoilerHidden => '［ネタバレを非表示］';
	@override String get metadataMissing => 'メタデータを取得できません';
	@override String get addedToDownloads => 'ダウンロードに追加しました。';
	@override String get originalBuild => 'オリジナル版';
	@override String get rollback => '以前のバージョンに戻す';
	@override String get rollbackPrompt => '以前インストールしていたバージョンに戻しますか？';
	@override String get saveLocations => 'セーブデータの場所';
	@override String get manifestHelp => '自動検出の代わりにルールを使う場合は、信頼できるローカルの Ludusavi マニフェストと、記載どおりのゲーム名を指定してください。';
	@override String get manifestPath => 'マニフェストの絶対パス';
	@override String get manifestTitle => 'マニフェスト内のゲーム名';
	@override String get discoverSaves => '自動検出を使う';
	@override String get extraSaveFolders => '追加のセーブフォルダー';
	@override String get extraSaveHelp => 'ゲームの実行ファイルからの相対パスを1行に1つ入力します。UserData/Slots など、セーブ専用のフォルダーだけを指定してください。';
	@override String get syncRegistry => '指定した Windows レジストリの値を含める';
	@override String get registryHelp => 'マニフェストにセーブ用のキーが必要です。HKEY_CURRENT_USER/Software/Studio/Game/Progress など、同期を許可する値を1行に1つ入力します。アカウント情報は含めないでください。';
	@override String get registryValues => 'レジストリの値';
	@override String get reviewSaves => '場所を確認';
	@override String get confirmSaves => 'このゲームの設定を保存';
	@override String get reviewSaveHelp => 'ここにあるファイルと値がアップロードされます。復元時に、選択した場所のファイルが上書きまたは削除されることがあります。';
	@override String get automaticSaves => '自動検出';
	@override String get invalidSaveFolder => '追加フォルダーを確認してください。ゲーム内の重複しない相対パスを指定し、リンクや親フォルダーは使わないでください。';
	@override String get invalidManifest => 'ローカルのマニフェスト、正確なゲーム名、対応するセーブルールを確認してください。';
	@override String get invalidRegistry => 'レジストリキーと値の名前を確認してください。許可したゲームの値だけが対象です。';
	@override String get reviewManifestAgain => 'セーブルールの確認が必要です。「セーブデータの場所」で現在のマニフェストを確認してください。';
	@override String get rulesSaved => 'セーブデータの場所を更新しました。';
	@override String get discoveryRestored => 'セーブデータの自動検出に戻しました。';
	@override String get keepAndUpload => 'この端末のデータを残してアップロード';
	@override String get keepLocal => 'この端末のデータを残す';
	@override String get restoreSaves => 'セーブデータを復元';
	@override String get uploadPrompt => 'この端末のセーブデータをほかの端末でも最新版として使いますか？';
	@override String get restorePrompt => 'この端末のセーブデータを選んだバージョンに置き換え、サーバーの最新版にしますか？';
	@override String get savesSynced => 'セーブデータを同期しました。';
	@override String get noHosts => '利用できるホストがありません。ホストの状態とアクセス権を確認してください。';
	@override String get stopPrompt => 'ホスト上のゲームを終了しますか？ 保存していない進行状況が失われることがあります。';
	@override String get streamLost => 'ストリーミングが切断されました。「ストリーミング」を選んで再接続してください。';
	@override String get repair => '更新または修復';
	@override String get detach => '切断して後で再開';
	@override String get noDownloads => 'ダウンロード待ちの項目はありません';
	@override String get baseGame => 'ゲーム本体';
	@override String get pausedAfterError => 'エラーのため一時停止中';
	@override String get saveRecoveryRequired => 'セーブデータの復元が中断されました。同期やゲームの更新を行う前に、以前のセーブデータを復旧してください。';
	@override String get queued => '待機中';
	@override String get none => 'なし';
	@override String get mild => '軽度';
	@override String get all => 'すべて';
	@override String get reduceTransparency => '透明度を下げる';
	@override String get technicalTags => '技術タグを表示';
	@override String get contentTags => '内容タグを表示';
	@override String get editions => 'エディション';
	@override String get publishers => '発売元';
	@override String get sexualTags => '性的な内容のタグを表示';
	@override String get spoilers => 'ネタバレ';
	@override String get sexualImages => '性的な描写のある画像';
	@override String get violentImages => '暴力描写のある画像';
	@override String get remotePlay => 'リモートプレイ';
	@override String get preferWebRtc => 'WebSocket の代わりに WebRTC を使う';
	@override String get highFrameRate => '30 fps の代わりに 60 fps をリクエストする';
	@override String get softwareDecode => 'ソフトウェアデコードを使う';
	@override String get localPlay => 'ローカルプレイ';
	@override String get syncAutomatically => '起動時と終了時にセーブデータを同期';
	@override String get useWine => 'UMU の代わりに Wine を使う';
	@override String get japaneseLocale => '日本語ロケール';
	@override String get protonPath => 'Proton のディレクトリ';
	@override String get currentSave => '最新版 · ';
	@override String get conflictingSave => '競合 · ';
	@override String saveFileCount({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(n,
		other: '${n} ファイル',
	);
	@override String saveByteCount({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(n,
		other: '${n} バイト',
	);
	@override String saveDescription({required Object heading, required Object date, required Object files, required Object bytes}) => '${heading}${date}\n${files} · ${bytes}';
	@override String durationMinutes({required Object length}) => '${length}分';
	@override String numberedScreenshot({required Object number}) => 'スクリーンショット ${number}';
	@override String get sessionSuspended => '一時停止中';
	@override String get sessionRunning => 'プレイ中';
	@override String get sessionWaiting => '接続待ち';
	@override String get sessionClosing => 'セッションを終了しています…';
	@override String get sessionInUse => '別のセッションが開いたままの可能性があります。端末を共有する前に、そのセッションを閉じて再試行してください。';
	@override String get sessionCleanupFailed => 'セッションを終了できませんでした。ファイルにアクセスできる状態かもしれません。使用中のアプリを閉じて再試行してから、端末を共有してください。';
	@override String get takeOver => '引き継ぐ';
	@override String takeOverPrompt({required Object host}) => '${host} に接続すると現在の接続が切断されます。引き継ぎますか？';
	@override String get sessionChanged => 'セッションの状態が変わりました。「ストリーミング」でホストを確認してください。';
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
			'changeServer' => 'サーバーアドレスを変更',
			'changeServerHelp' => '接続に成功すると保存されます。',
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
			'profileRequired' => 'プロフィールとアクセストークンを入力するか、オフラインで開いてください。',
			'invalidServer' => 'クエリパラメータを含まない HTTPS のサーバーアドレスを入力してください。',
			'welcomeHeading' => 'ビジュアルノベルの\nライブラリ',
			'welcomeBody' => 'この端末にインストールするか、ホストからストリーミングでプレイできます。',
			'openLibrary' => 'ライブラリを開く',
			'serverAddress' => 'サーバーアドレス',
			'profileName' => 'ローカルプロフィール',
			'profileHelp' => 'アカウントごとに別のプロフィールを使ってください。',
			'accessToken' => 'アクセストークン',
			'tokenHelp' => '接続中のみメモリに保持します。',
			'openOffline' => 'オフラインで開く',
			'passphrase' => 'パスフレーズ',
			'asciiMinimum' => '表示可能な ASCII 文字で12文字以上',
			'lengthMinimum' => '12文字以上',
			'openFailure' => 'ライブラリを開けませんでした。',
			'connected' => '接続中',
			'offline' => 'オフライン',
			'openSteam' => 'インストール済みの Steam ゲームを開く',
			'searchSteam' => 'インストール済みの Steam ゲームを検索',
			'noSteam' => 'インストール済みの Steam ゲームが見つかりません。',
			'carousel' => 'カルーセル',
			'gridView' => 'グリッド',
			'refreshFailed' => '更新に失敗したため、前回同期したライブラリを表示しています。',
			'offlineLibrary' => 'オフライン · 保存済みのライブラリ情報を表示しています',
			'syncingLibrary' => 'ライブラリを同期中…',
			'noMatches' => '該当する作品がありません',
			'nothingInstalled' => 'この端末にはゲームがインストールされていません。',
			'emptyLibrary' => 'ライブラリは空です。',
			'tags' => 'タグ',
			'screenshots' => 'スクリーンショット',
			'characters' => 'キャラクター',
			'releases' => 'リリースとパッチ',
			'relations' => '関連作品',
			'links' => 'リンク',
			'spoilerHidden' => '［ネタバレを非表示］',
			'metadataMissing' => 'メタデータを取得できません',
			'addedToDownloads' => 'ダウンロードに追加しました。',
			'originalBuild' => 'オリジナル版',
			'rollback' => '以前のバージョンに戻す',
			'rollbackPrompt' => '以前インストールしていたバージョンに戻しますか？',
			'saveLocations' => 'セーブデータの場所',
			'manifestHelp' => '自動検出の代わりにルールを使う場合は、信頼できるローカルの Ludusavi マニフェストと、記載どおりのゲーム名を指定してください。',
			'manifestPath' => 'マニフェストの絶対パス',
			'manifestTitle' => 'マニフェスト内のゲーム名',
			'discoverSaves' => '自動検出を使う',
			'extraSaveFolders' => '追加のセーブフォルダー',
			'extraSaveHelp' => 'ゲームの実行ファイルからの相対パスを1行に1つ入力します。UserData/Slots など、セーブ専用のフォルダーだけを指定してください。',
			'syncRegistry' => '指定した Windows レジストリの値を含める',
			'registryHelp' => 'マニフェストにセーブ用のキーが必要です。HKEY_CURRENT_USER/Software/Studio/Game/Progress など、同期を許可する値を1行に1つ入力します。アカウント情報は含めないでください。',
			'registryValues' => 'レジストリの値',
			'reviewSaves' => '場所を確認',
			'confirmSaves' => 'このゲームの設定を保存',
			'reviewSaveHelp' => 'ここにあるファイルと値がアップロードされます。復元時に、選択した場所のファイルが上書きまたは削除されることがあります。',
			'automaticSaves' => '自動検出',
			'invalidSaveFolder' => '追加フォルダーを確認してください。ゲーム内の重複しない相対パスを指定し、リンクや親フォルダーは使わないでください。',
			'invalidManifest' => 'ローカルのマニフェスト、正確なゲーム名、対応するセーブルールを確認してください。',
			'invalidRegistry' => 'レジストリキーと値の名前を確認してください。許可したゲームの値だけが対象です。',
			'reviewManifestAgain' => 'セーブルールの確認が必要です。「セーブデータの場所」で現在のマニフェストを確認してください。',
			'rulesSaved' => 'セーブデータの場所を更新しました。',
			'discoveryRestored' => 'セーブデータの自動検出に戻しました。',
			'keepAndUpload' => 'この端末のデータを残してアップロード',
			'keepLocal' => 'この端末のデータを残す',
			'restoreSaves' => 'セーブデータを復元',
			'uploadPrompt' => 'この端末のセーブデータをほかの端末でも最新版として使いますか？',
			'restorePrompt' => 'この端末のセーブデータを選んだバージョンに置き換え、サーバーの最新版にしますか？',
			'savesSynced' => 'セーブデータを同期しました。',
			'noHosts' => '利用できるホストがありません。ホストの状態とアクセス権を確認してください。',
			'stopPrompt' => 'ホスト上のゲームを終了しますか？ 保存していない進行状況が失われることがあります。',
			'streamLost' => 'ストリーミングが切断されました。「ストリーミング」を選んで再接続してください。',
			'repair' => '更新または修復',
			'detach' => '切断して後で再開',
			'noDownloads' => 'ダウンロード待ちの項目はありません',
			'baseGame' => 'ゲーム本体',
			'pausedAfterError' => 'エラーのため一時停止中',
			'saveRecoveryRequired' => 'セーブデータの復元が中断されました。同期やゲームの更新を行う前に、以前のセーブデータを復旧してください。',
			'queued' => '待機中',
			'none' => 'なし',
			'mild' => '軽度',
			'all' => 'すべて',
			'reduceTransparency' => '透明度を下げる',
			'technicalTags' => '技術タグを表示',
			'contentTags' => '内容タグを表示',
			'editions' => 'エディション',
			'publishers' => '発売元',
			'sexualTags' => '性的な内容のタグを表示',
			'spoilers' => 'ネタバレ',
			'sexualImages' => '性的な描写のある画像',
			'violentImages' => '暴力描写のある画像',
			'remotePlay' => 'リモートプレイ',
			'preferWebRtc' => 'WebSocket の代わりに WebRTC を使う',
			'highFrameRate' => '30 fps の代わりに 60 fps をリクエストする',
			'softwareDecode' => 'ソフトウェアデコードを使う',
			'localPlay' => 'ローカルプレイ',
			'syncAutomatically' => '起動時と終了時にセーブデータを同期',
			'useWine' => 'UMU の代わりに Wine を使う',
			'japaneseLocale' => '日本語ロケール',
			'protonPath' => 'Proton のディレクトリ',
			'currentSave' => '最新版 · ',
			'conflictingSave' => '競合 · ',
			'saveFileCount' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(n, other: '${n} ファイル', ),
			'saveByteCount' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('ja'))(n, other: '${n} バイト', ),
			'saveDescription' => ({required Object heading, required Object date, required Object files, required Object bytes}) => '${heading}${date}\n${files} · ${bytes}',
			'durationMinutes' => ({required Object length}) => '${length}分',
			'numberedScreenshot' => ({required Object number}) => 'スクリーンショット ${number}',
			'sessionSuspended' => '一時停止中',
			'sessionRunning' => 'プレイ中',
			'sessionWaiting' => '接続待ち',
			'sessionClosing' => 'セッションを終了しています…',
			'sessionInUse' => '別のセッションが開いたままの可能性があります。端末を共有する前に、そのセッションを閉じて再試行してください。',
			'sessionCleanupFailed' => 'セッションを終了できませんでした。ファイルにアクセスできる状態かもしれません。使用中のアプリを閉じて再試行してから、端末を共有してください。',
			'takeOver' => '引き継ぐ',
			'takeOverPrompt' => ({required Object host}) => '${host} に接続すると現在の接続が切断されます。引き継ぎますか？',
			'sessionChanged' => 'セッションの状態が変わりました。「ストリーミング」でホストを確認してください。',
			_ => null,
		};
	}
}
