import 'dart:convert';
import 'dart:typed_data';

import 'package:vnvault_client/validation.dart' show validVndbId;

import '../../core/preferences.dart';

typedef Fields = Map<String, dynamic>;

List<Fields> objects(Object? raw) =>
    raw is List ? raw.whereType<Fields>().toList() : const [];

String label(Object? value) => value is String ? value.trim() : '';

final _spoilerTag = RegExp(
  r'\[/spoiler\s*\]|\[spoiler\s*(?:\]|=[^\[\]]*\]?|$)',
  caseSensitive: false,
);

/// Descriptions have ungraded spoiler blocks. Only the highest setting
/// reveals their contents. An unclosed block hides the remaining text.
String visibleDescription(
  Object? value,
  Preferences prefs,
  String hiddenLabel,
) {
  final text = label(value);
  if (prefs.spoiler == 2) return text.replaceAll(_spoilerTag, '');
  final visible = StringBuffer();
  var depth = 0;
  var start = 0;
  for (final tag in _spoilerTag.allMatches(text)) {
    if (depth == 0) visible.write(text.substring(start, tag.start));
    if (text[tag.start + 1] == '/') {
      if (depth > 0) depth--;
    } else {
      if (depth == 0) visible.write(hiddenLabel);
      depth++;
    }
    start = tag.end;
  }
  if (depth == 0) visible.write(text.substring(start));
  return visible.toString();
}

String names(Object? values) =>
    objects(values)
        .map((item) => label(item['name']))
        .where((name) => name.isNotEmpty)
        .join(', ');

bool permitted(Fields item, Preferences prefs) {
  final spoiler = item['spoiler'];
  if (spoiler is! num || spoiler > prefs.spoiler || spoiler < 0) return false;
  return switch (item['category']) {
    'cont' => prefs.content,
    'ero' => prefs.sensitive,
    'tech' => prefs.technical,
    _ => true,
  };
}

/// Fails closed unless both `sexual` and `violence` ratings are finite,
/// non-negative numbers within [prefs]. When [requireVotes] is true, also
/// requires a finite positive `votecount` (raw VNDB imagery). Reviewed covers
/// omit `votecount` after moderator sign-off.
bool isAllowedArtworkRating(
  Fields value,
  Preferences prefs, {
  bool requireVotes = false,
}) {
  final sex = value['sexual'];
  final violence = value['violence'];
  if (requireVotes) {
    final votes = value['votecount'];
    if (votes is! num || !votes.isFinite || votes <= 0) return false;
  }
  return sex is num &&
      violence is num &&
      sex.isFinite &&
      violence.isFinite &&
      sex >= 0 &&
      violence >= 0 &&
      sex <= prefs.sexual &&
      violence <= prefs.violence;
}

bool _allowedImage(Fields value, Preferences prefs) =>
    value['votecount'] != 0 && isAllowedArtworkRating(value, prefs);

Uri? artwork(Object? value, Preferences prefs, {bool small = false}) {
  if (value is! Fields || !_allowedImage(value, prefs)) return null;
  final thumbnail = label(value['thumbnail']);
  final uri = Uri.tryParse(
    small && thumbnail.isNotEmpty ? thumbnail : label(value['url']),
  );
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
}

class Novel {
  Novel(
    this.id,
    this.title,
    this.folder,
    this.installed,
    this.metadata, {
    this._cachedCover,
  });

  final int id;
  final String title, folder;
  final bool installed;
  final Fields metadata;
  Uint8List? _cachedCover;

  Uint8List? get cachedCover => _cachedCover;

  /// Cache bytes only after both ratings permit display. The grid and detail
  /// views reuse the same reviewed rendition, including offline.
  Uint8List? reviewedCover(Preferences prefs) {
    final selection = metadata['reviewedCover'];
    if (selection is! Fields || !_allowedImage(selection, prefs)) return null;
    final data = selection['bytes'];
    const maxBase64Length = ((512 * 1024 + 2) ~/ 3) * 4;
    if (data is! String || data.isEmpty || data.length > maxBase64Length) {
      return null;
    }
    try {
      return _cachedCover ??= base64Decode(data);
    } on FormatException {
      return null;
    }
  }

  static Fields decode(String? data) {
    if (data == null) return {};
    try {
      final value = jsonDecode(data);
      return value is Fields ? value : {};
    } on FormatException {
      return {};
    }
  }

  String get developer => names(metadata['developers']);

  /// Preserve a distinct provider title when the shelf has a custom name.
  String get alternateTitles {
    final titles =
        {
          label(metadata['title']),
          if (metadata['aliases'] case final List<Object?> aliases)
            ...aliases.map(label),
        }..removeAll([
          '',
          title.trim(),
          label(metadata['original']),
          label(metadata['romaji']),
        ]);
    return titles.join(' · ');
  }

  String get publishers => {
    for (final publisher in objects(metadata['publishers']))
      if (label(publisher['name']).isNotEmpty) label(publisher['name']),
    for (final release in objects(metadata['releases']))
      for (final producer in objects(release['producers']))
        if (producer['publisher'] == true && label(producer['name']).isNotEmpty)
          label(producer['name']),
  }.join(', ');

  // A match groups copies for browsing only. Installs and saves always use
  // the folder's own database ID. Named episodes retain independent cards.
  static final _episode = RegExp(
    r'(?:^|[ /._-])(?:ep(?:isode)?|chapter|part|vol(?:ume)?)[ ._-]*[0-9]+'
    r'|第[0-9０-９一二三四五六七八九十]+[話章巻]',
    caseSensitive: false,
  );
  (String, int?) get editionKey {
    final id = label(metadata['id']);
    if (!validVndbId.hasMatch(id) ||
        _episode.hasMatch(folder) ||
        _episode.hasMatch(title)) {
      return ('', this.id);
    }
    return (id, null);
  }

  static List<Novel> forShelf(Iterable<Novel> matches) {
    final groups = <(String, int?), Novel>{};
    for (final novel in matches) {
      final key = novel.editionKey;
      final current = groups[key];
      if (current == null || (!current.installed && novel.installed)) {
        groups[key] = novel;
      }
    }
    return groups.values.toList();
  }

  List<Fields> tags(Preferences prefs) =>
      objects(metadata['tags']).where((tag) => permitted(tag, prefs)).toList();
  List<Fields> characters(Preferences prefs) =>
      objects(metadata['characters'])
          .where((item) => permitted(item, prefs))
          .toList();
  bool matches(String text, Preferences prefs) {
    final terms = text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty);
    if (terms.isEmpty) return true;
    final searchable = [
      title,
      folder,
      metadata['title'],
      metadata['id'],
      metadata['aliases'],
      metadata['original'],
      metadata['romaji'],
      names(metadata['publishers']),
      for (final name in objects(metadata['titles'])) ...[
        name['title'],
        name['latin'],
        name['lang'],
      ],
      metadata['languages'],
      metadata['store'],
      for (final link in objects(metadata['links'])) ...[
        link['label'],
        link['name'],
      ],
      developer,
      names(tags(prefs)),
      for (final character in characters(prefs)) ...[
        character['name'],
        character['original'],
        names(character['voices']),
        names(
          objects(character['traits'])
              .where((trait) => permitted(trait, prefs))
              .toList(),
        ),
      ],
      for (final release in objects(metadata['releases'])) ...[
        release['title'],
        for (final language in objects(release['languages'])) language['lang'],
        if (release['languages'] case final List<Object?> languages)
          ...languages.whereType<String>(),
        release['platforms'],
        names(release['producers']),
      ],
    ].where((it) => it != null).join(' ').toLowerCase();
    return terms.every(
      (word) => word.startsWith('-') && word.length > 1
          ? !searchable.contains(word.substring(1))
          : searchable.contains(word),
    );
  }
}
