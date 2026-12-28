import 'dart:io';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import 'preferences.dart';
import 'stores.dart';

part 'local_workspace_database_io.g.dart';

class LocalGames extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text()();
  TextColumn get folderPath => text().unique()();
  TextColumn get executablePath => text()();
  TextColumn get coverPath => text().nullable()();
  IntColumn get steamAppId => integer().nullable()();
  DateTimeColumn get addedAt => dateTime()();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
}

class WorkspaceOptions extends Table {
  IntColumn get slot => integer()();
  TextColumn get preferences => text()();

  @override
  Set<Column> get primaryKey => {slot};
}

/// Separate Drift database stored at `<support>/local/workspace.sqlite`.
/// Never stored inside Private Vault and never mixed with `LibraryDatabase`.
@DriftDatabase(tables: [LocalGames, WorkspaceOptions])
class LocalWorkspaceDatabase extends _$LocalWorkspaceDatabase
    implements PreferencesStore {
  LocalWorkspaceDatabase(File file)
    : super(
        DatabaseConnection(
          NativeDatabase.createInBackground(file),
          closeStreamsSynchronously: true,
        ),
      );

  LocalWorkspaceDatabase.memory()
    : super(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );

  factory LocalWorkspaceDatabase.forSupport(Directory support) {
    final directory = Directory(p.join(support.path, 'local'));
    if (!directory.existsSync()) {
      directory.createSync(recursive: true);
    }
    return LocalWorkspaceDatabase(File(p.join(directory.path, 'workspace.sqlite')));
  }

  factory LocalWorkspaceDatabase.openAtPath(String supportPath) =>
      LocalWorkspaceDatabase.forSupport(Directory(supportPath));

  @override
  int get schemaVersion => 1;

  Future<List<LocalGame>> allGames() =>
      (select(localGames)..orderBy([(row) => OrderingTerm.asc(row.title)])).get();

  Stream<List<LocalGame>> watchGames() =>
      (select(localGames)..orderBy([(row) => OrderingTerm.asc(row.title)]))
          .watch();

  Future<int> addGame({
    required String title,
    required String folderPath,
    required String executablePath,
    String? coverPath,
    int? steamAppId,
    DateTime? addedAt,
    DateTime? lastPlayedAt,
  }) => into(localGames).insert(
    LocalGamesCompanion.insert(
      title: title,
      folderPath: folderPath,
      executablePath: executablePath,
      coverPath: Value(coverPath),
      steamAppId: Value(steamAppId),
      addedAt: addedAt ?? DateTime.now().toUtc(),
      lastPlayedAt: Value(lastPlayedAt),
    ),
  );

  Future<void> removeGame(int id) =>
      (delete(localGames)..where((row) => row.id.equals(id))).go();

  Future<void> updateGame(
    int id, {
    String? title,
    String? folderPath,
    String? executablePath,
    String? coverPath,
    bool clearCover = false,
    int? steamAppId,
    bool clearSteamAppId = false,
    DateTime? lastPlayedAt,
  }) => (update(localGames)..where((row) => row.id.equals(id))).write(
    LocalGamesCompanion(
      title: title == null ? const Value.absent() : Value(title),
      folderPath: folderPath == null ? const Value.absent() : Value(folderPath),
      executablePath: executablePath == null
          ? const Value.absent()
          : Value(executablePath),
      coverPath: clearCover
          ? const Value(null)
          : coverPath == null
          ? const Value.absent()
          : Value(coverPath),
      steamAppId: clearSteamAppId
          ? const Value(null)
          : steamAppId == null
          ? const Value.absent()
          : Value(steamAppId),
      lastPlayedAt: lastPlayedAt == null
          ? const Value.absent()
          : Value(lastPlayedAt),
    ),
  );

  Future<void> markPlayed(int id, DateTime when) =>
      (update(localGames)..where((row) => row.id.equals(id))).write(
        LocalGamesCompanion(lastPlayedAt: Value(when)),
      );

  Future<Preferences> preferences() async {
    final saved = await select(workspaceOptions).getSingleOrNull();
    if (saved == null) return const Preferences();
    try {
      return PreferencesMapper.fromJson(saved.preferences);
    } on FormatException {
      return const Preferences();
    } on MapperException {
      return const Preferences();
    }
  }

  Future<void> savePreferences(Preferences value) =>
      into(workspaceOptions).insertOnConflictUpdate(
        WorkspaceOption(slot: 0, preferences: value.toJson()),
      );

  @override
  Future<void> save(Preferences value) => savePreferences(value);
}
