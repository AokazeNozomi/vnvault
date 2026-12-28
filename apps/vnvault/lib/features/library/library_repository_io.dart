import 'dart:io';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/preferences.dart';
import '../../core/stores.dart';

part 'library_repository_io.g.dart';

@Riverpod(keepAlive: true)
LibraryDatabase libraryDatabase(Ref ref) =>
    throw StateError('No server selected');

class Titles extends Table {
  IntColumn get entry => integer()();
  TextColumn get name => text()();
  TextColumn get folder => text()();
  TextColumn get metadata => text().nullable()();
  @override
  Set<Column> get primaryKey => {entry};
}

class ProfileOptions extends Table {
  IntColumn get slot => integer()();
  TextColumn get preferences => text()();
  @override
  Set<Column> get primaryKey => {slot};
}

class SaveMappings extends Table {
  IntColumn get entry => integer()();
  TextColumn get folder => text()();
  TextColumn get manifestPath => text()();
  TextColumn get manifestTitle => text()();
  TextColumn get manifestDigest => text().withDefault(const Constant(''))();
  TextColumn get extraDirectories => text().withDefault(const Constant(''))();
  TextColumn get registryValues => text().withDefault(const Constant(''))();
  @override
  Set<Column> get primaryKey => {entry};
}

@DriftDatabase(tables: [Titles, ProfileOptions, SaveMappings])
class LibraryDatabase extends _$LibraryDatabase
    implements PreferencesStore, SaveMappingStore {
  LibraryDatabase(File file)
    : super(
        DatabaseConnection(
          NativeDatabase.createInBackground(file),
          closeStreamsSynchronously: true,
        ),
      );
  LibraryDatabase.memory()
    : super(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );

  factory LibraryDatabase.forHome(
    Directory home, {
    required bool private,
    required bool inMemory,
  }) => inMemory
      ? LibraryDatabase.memory()
      : LibraryDatabase(
          File(
            p.join(
              home.path,
              private ? 'vault_library.sqlite' : 'library.sqlite',
            ),
          ),
        );

  @override
  int get schemaVersion => 3;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(saveMappings);
      } else if (from < 3) {
        await m.addColumn(saveMappings, saveMappings.manifestDigest);
        await m.addColumn(saveMappings, saveMappings.extraDirectories);
        await m.addColumn(saveMappings, saveMappings.registryValues);
      }
    },
  );
  @override
  Future<TitleEntry?> titleEntry(int id) async {
    final row = await title(id);
    return row == null ? null : (name: row.name, folder: row.folder);
  }

  @override
  Future<SavedMapping?> loadMapping(int id, String folder) async {
    final row = await mapping(id, folder);
    return row == null
        ? null
        : SavedMapping(
            manifestPath: row.manifestPath,
            manifestTitle: row.manifestTitle,
            manifestDigest: row.manifestDigest,
            extraDirectories: row.extraDirectories,
            registryValues: row.registryValues,
          );
  }

  Future<SaveMapping?> mapping(int id, String folder) =>
      (select(saveMappings)
            ..where((r) => r.entry.equals(id) & r.folder.equals(folder)))
          .getSingleOrNull();
  @override
  Future<void> setMapping(
    int id,
    String folder,
    String path,
    String title, {
    String manifestDigest = '',
    String extraDirectories = '',
    String registryValues = '',
  }) async {
    if (path.isEmpty && extraDirectories.isEmpty) {
      await (delete(saveMappings)..where((r) => r.entry.equals(id))).go();
    } else {
      await into(saveMappings).insertOnConflictUpdate(
        SaveMapping(
          entry: id,
          folder: folder,
          manifestPath: path,
          manifestTitle: title,
          manifestDigest: manifestDigest,
          extraDirectories: extraDirectories,
          registryValues: registryValues,
        ),
      );
    }
  }

  Future<Preferences> preferences() async {
    final saved = await select(profileOptions).getSingleOrNull();
    if (saved == null) return const Preferences();
    try {
      return PreferencesMapper.fromJson(saved.preferences);
    } on FormatException {
      return const Preferences();
    } on MapperException {
      return const Preferences();
    }
  }

  @override
  Future<void> save(Preferences value) => into(
    profileOptions,
  ).insertOnConflictUpdate(ProfileOption(slot: 0, preferences: value.toJson()));
  Future<void> replaceTitles(List<Title> entries) => transaction(() async {
    await delete(titles).go();
    await batch((batch) => batch.insertAll(titles, entries));
  });
  Future<List<Title>> all() =>
      (select(titles)..orderBy([(row) => OrderingTerm.asc(row.name)])).get();
  Future<Title?> title(int id) =>
      (select(titles)..where((row) => row.entry.equals(id))).getSingleOrNull();
  Future<void> updateMetadata(int id, String json) =>
      (update(titles)..where((row) => row.entry.equals(id))).write(
        TitlesCompanion(metadata: Value(json)),
      );
}
