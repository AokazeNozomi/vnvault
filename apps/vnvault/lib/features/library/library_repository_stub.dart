import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/preferences.dart';
import '../../core/stores.dart';

final libraryDatabaseProvider = Provider<LibraryDatabase>(
  (ref) => throw StateError('No server selected'),
);

class Title {
  const Title({
    required this.entry,
    required this.name,
    required this.folder,
    this.metadata,
  });

  final int entry;
  final String name;
  final String folder;
  final String? metadata;
}

class LibraryDatabase implements PreferencesStore, SaveMappingStore {
  LibraryDatabase.memory();

  final _titles = <int, Title>{};
  Preferences _preferences = const Preferences();

  @override
  Future<TitleEntry?> titleEntry(int id) async {
    final row = _titles[id];
    return row == null ? null : (name: row.name, folder: row.folder);
  }

  @override
  Future<SavedMapping?> loadMapping(int id, String folder) async => null;

  @override
  Future<void> setMapping(
    int id,
    String folder,
    String path,
    String title, {
    String manifestDigest = '',
    String extraDirectories = '',
    String registryValues = '',
  }) async {}

  Future<Preferences> preferences() async => _preferences;

  @override
  Future<void> save(Preferences value) async {
    _preferences = value;
  }

  Future<void> replaceTitles(List<Title> entries) async {
    _titles
      ..clear()
      ..addEntries(entries.map((entry) => MapEntry(entry.entry, entry)));
  }

  Future<List<Title>> all() async {
    final rows = _titles.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return rows;
  }

  Future<Title?> title(int id) async => _titles[id];

  Future<void> updateMetadata(int id, String json) async {
    final row = _titles[id];
    if (row == null) return;
    _titles[id] = Title(
      entry: row.entry,
      name: row.name,
      folder: row.folder,
      metadata: json,
    );
  }

  Future<void> close() async {}
}
