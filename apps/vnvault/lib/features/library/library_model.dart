import 'dart:convert';

import '../../core/profile.dart';

typedef Fields = Map<String, dynamic>;

List<Fields> objects(Object? raw) =>
    raw is List ? raw.whereType<Fields>().toList() : const [];

String label(Object? value) => value is String ? value.trim() : '';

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

Uri? artwork(Object? value, Preferences prefs, {bool small = false}) {
  if (value is! Fields) return null;
  final sex = value['sexual'], violence = value['violence'];
  if (value['votecount'] == 0 ||
      sex is! num ||
      violence is! num ||
      !sex.isFinite ||
      !violence.isFinite ||
      sex < 0 ||
      violence < 0 ||
      sex > prefs.sexual ||
      violence > prefs.violence) {
    return null;
  }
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
  Novel(this.id, this.title, this.folder, this.installed, this.metadata);
  final int id;
  final String title, folder;
  final bool installed;
  final Fields metadata;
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
  static final _vndb = RegExp(r'^v[1-9][0-9]{0,9}$');
  static final _episode = RegExp(
    r'(?:^|[ /._-])(?:ep(?:isode)?|chapter|part|vol(?:ume)?)[ ._-]*[0-9]+'
    r'|第[0-9０-９一二三四五六七八九十]+[話章巻]',
    caseSensitive: false,
  );
  (String, int?) get editionKey {
    final id = label(metadata['id']);
    if (!_vndb.hasMatch(id) ||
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
