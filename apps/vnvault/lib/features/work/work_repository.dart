import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

part 'work_repository.g.dart';

class Downloads extends Table {
  IntColumn get entry => integer()();
  TextColumn get title => text()();
  TextColumn get patch => text()();
  BoolColumn get paused => boolean().withDefault(const Constant(false))();
  BoolColumn get saveRecovery => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {entry};
}

@DriftDatabase(tables: [Downloads])
class WorkDatabase extends _$WorkDatabase {
  WorkDatabase(File file) : super(NativeDatabase(file));
  WorkDatabase.memory() : super(NativeDatabase.memory());
  @override
  int get schemaVersion => 2;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.addColumn(downloads, downloads.saveRecovery);
    },
  );
  Future<List<Download>> all() => select(downloads).get();
  Future<void> enqueue(Download task) =>
      into(downloads).insertOnConflictUpdate(task);
  Future<void> remove(int id) =>
      (delete(downloads)..where((row) => row.entry.equals(id))).go();
}
