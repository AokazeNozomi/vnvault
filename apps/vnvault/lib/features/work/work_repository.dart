import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../connections/connection_controller.dart';

part 'work_repository.g.dart';

@Riverpod(keepAlive: true)
WorkDatabase workDatabase(Ref ref) {
  final connection = ref.watch(connectionProvider);
  final db = WorkDatabase.forHome(
    connection.home,
    inMemory: connection.inMemory,
  );
  Future<void>? closing;
  Future<void> close() => closing ??= db.close();

  connection.registerCleanup(close);
  ref.onDispose(() => unawaited(close()));
  return db;
}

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
  WorkDatabase(File file)
    : super(
        DatabaseConnection(
          NativeDatabase.createInBackground(file),
          closeStreamsSynchronously: true,
        ),
      );
  WorkDatabase.memory()
    : super(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );

  factory WorkDatabase.forHome(Directory home, {required bool inMemory}) =>
      inMemory
      ? WorkDatabase.memory()
      : WorkDatabase(File(p.join(home.path, 'work.sqlite')));

  @override
  int get schemaVersion => 2;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.addColumn(downloads, downloads.saveRecovery);
    },
  );
  Future<List<Download>> all() => select(downloads).get();
  Stream<List<Download>> watchAll() => select(downloads).watch();
  Future<void> enqueue(Download task) =>
      into(downloads).insertOnConflictUpdate(task);
  Future<void> remove(int id) =>
      (delete(downloads)..where((row) => row.entry.equals(id))).go();
}
