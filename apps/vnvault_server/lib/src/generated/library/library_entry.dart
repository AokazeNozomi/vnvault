/* AUTOMATICALLY GENERATED CODE DO NOT MODIFY */
/*   To generate run: "serverpod generate"    */

// ignore_for_file: implementation_imports
// ignore_for_file: library_private_types_in_public_api
// ignore_for_file: non_constant_identifier_names
// ignore_for_file: public_member_api_docs
// ignore_for_file: type_literal_in_constant_pattern
// ignore_for_file: use_super_parameters
// ignore_for_file: invalid_use_of_internal_member

// ignore_for_file: no_leading_underscores_for_library_prefixes
import 'dart:async' as _ida;

import 'package:serverpod/serverpod.dart' as _is;

abstract class LibraryEntry
    implements _is.TableRow<int?>, _is.ProtocolSerialization {
  LibraryEntry._({
    this.id,
    required this.folder,
    required this.executable,
    required this.title,
    this.vndbId,
  });

  factory LibraryEntry({
    int? id,
    required String folder,
    required String executable,
    required String title,
    String? vndbId,
  }) = _LibraryEntryImpl;

  factory LibraryEntry.fromJson(Map<String, dynamic> jsonSerialization) {
    return LibraryEntry(
      id: jsonSerialization['id'] as int?,
      folder: jsonSerialization['folder'] as String,
      executable: jsonSerialization['executable'] as String,
      title: jsonSerialization['title'] as String,
      vndbId: jsonSerialization['vndbId'] as String?,
    );
  }

  static final t = LibraryEntryTable();

  static const db = LibraryEntryRepository._();

  @override
  int? id;

  String folder;

  String executable;

  String title;

  String? vndbId;

  @override
  _is.Table<int?> get table => t;

  /// Returns a shallow copy of this [LibraryEntry]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  LibraryEntry copyWith({
    int? id,
    String? folder,
    String? executable,
    String? title,
    String? vndbId,
  });
  @override
  Map<String, dynamic> toJson() {
    return {
      '__className__': 'LibraryEntry',
      if (id != null) 'id': id,
      'folder': folder,
      'executable': executable,
      'title': title,
      if (vndbId != null) 'vndbId': vndbId,
    };
  }

  @override
  Map<String, dynamic> toJsonForProtocol() {
    return {
      '__className__': 'LibraryEntry',
      if (id != null) 'id': id,
      'folder': folder,
      'executable': executable,
      'title': title,
      if (vndbId != null) 'vndbId': vndbId,
    };
  }

  static LibraryEntryInclude include() {
    return LibraryEntryInclude._();
  }

  static LibraryEntryIncludeList includeList({
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    LibraryEntryInclude? include,
  }) {
    return LibraryEntryIncludeList._(
      where: where,
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      include: include,
    );
  }

  @override
  String toString() {
    return _is.SerializationManager.encode(this);
  }
}

class _Undefined {}

class _LibraryEntryImpl extends LibraryEntry {
  _LibraryEntryImpl({
    int? id,
    required String folder,
    required String executable,
    required String title,
    String? vndbId,
  }) : super._(
         id: id,
         folder: folder,
         executable: executable,
         title: title,
         vndbId: vndbId,
       );

  /// Returns a shallow copy of this [LibraryEntry]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  @override
  LibraryEntry copyWith({
    Object? id = _Undefined,
    String? folder,
    String? executable,
    String? title,
    Object? vndbId = _Undefined,
  }) {
    return LibraryEntry(
      id: id is int? ? id : this.id,
      folder: folder ?? this.folder,
      executable: executable ?? this.executable,
      title: title ?? this.title,
      vndbId: vndbId is String? ? vndbId : this.vndbId,
    );
  }
}

class LibraryEntryUpdateTable extends _is.UpdateTable<LibraryEntryTable> {
  LibraryEntryUpdateTable(super.table);

  _is.ColumnValue<String, String> folder(String value) =>
      _is.ColumnValue(table.folder, value);

  _is.ColumnValue<String, String> executable(String value) =>
      _is.ColumnValue(table.executable, value);

  _is.ColumnValue<String, String> title(String value) =>
      _is.ColumnValue(table.title, value);

  _is.ColumnValue<String, String> vndbId(String? value) =>
      _is.ColumnValue(table.vndbId, value);
}

class LibraryEntryTable extends _is.Table<int?> {
  LibraryEntryTable({super.tableRelation}) : super(tableName: 'library_entry') {
    updateTable = LibraryEntryUpdateTable(this);
    folder = _is.ColumnString('folder', this);
    executable = _is.ColumnString('executable', this);
    title = _is.ColumnString('title', this);
    vndbId = _is.ColumnString('vndbId', this);
  }

  late final LibraryEntryUpdateTable updateTable;

  late final _is.ColumnString folder;

  late final _is.ColumnString executable;

  late final _is.ColumnString title;

  late final _is.ColumnString vndbId;

  @override
  List<_is.Column> get columns => [id, folder, executable, title, vndbId];
}

class LibraryEntryInclude extends _is.IncludeObject {
  LibraryEntryInclude._();

  @override
  Map<String, _is.Include?> get includes => {};

  @override
  _is.Table<int?> get table => LibraryEntry.t;
}

class LibraryEntryIncludeList extends _is.IncludeList {
  LibraryEntryIncludeList._({
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    super.limit,
    super.offset,
    super.orderBy,
    super.orderByList,
    super.include,
  }) {
    super.where = where?.call(LibraryEntry.t);
  }

  @override
  Map<String, _is.Include?> get includes => include?.includes ?? {};

  @override
  _is.Table<int?> get table => LibraryEntry.t;
}

class LibraryEntryRepository {
  const LibraryEntryRepository._();

  /// Returns a list of [LibraryEntry]s matching the given query parameters.
  ///
  /// Use [where] to specify which items to include in the return value.
  /// If none is specified, all items will be returned.
  ///
  /// To specify the order of the items use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// The maximum number of items can be set by [limit]. If no limit is set,
  /// all items matching the query will be returned.
  ///
  /// [offset] defines how many items to skip, after which [limit] (or all)
  /// items are read from the database.
  ///
  /// ```dart
  /// var persons = await Persons.db.find(
  ///   session,
  ///   where: (t) => t.lastName.equals('Jones'),
  ///   orderBy: (t) => t.firstName,
  ///   limit: 100,
  /// );
  /// ```
  Future<List<LibraryEntry>> find(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.find<LibraryEntry>(
      where: where?.call(LibraryEntry.t),
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      limit: limit,
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Emits [LibraryEntry]s matching the given query parameters every time the
  /// source tables are modified.
  ///
  /// Use [where] to specify which items to include in the return value.
  /// If none is specified, all items will be returned.
  ///
  /// To specify the order of the items use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// The maximum number of items can be set by [limit]. If no limit is set,
  /// all items matching the query will be returned.
  ///
  /// [offset] defines how many items to skip, after which [limit] (or all)
  /// items are read from the database.
  ///
  /// Use [throttle] to specify the minimum interval between queries. It can
  /// also be set to `null`, in which case the stream will only be throttled
  /// when its subscription is paused.
  ///
  /// Source tables are collected from the queried table, [where], [orderBy],
  /// [orderByList], and the [include] graph. [alsoTriggerOnTables] is added
  /// to that set. Pass [Table] instances such as `LibraryEntry.t`.
  ///
  /// Raw [Expression] SQL is not inspected. Tables referenced only in raw
  /// SQL must be passed via [alsoTriggerOnTables].
  ///
  /// The stream always reads committed state and never joins an ambient
  /// [Transaction]. Emissions for a write fire after that write commits.
  ///
  /// Currently only supported on SQLite. Calling this method on PostgreSQL
  /// throws an [UnsupportedError].
  ///
  /// ```dart
  /// var subscription = Persons.db.watch(
  ///   session,
  ///   where: (t) => t.lastName.equals('Jones'),
  ///   orderBy: (t) => t.firstName,
  ///   limit: 100,
  /// ).listen((persons) {
  ///   // Handle the latest matching rows.
  /// });
  /// ```
  _ida.Stream<List<LibraryEntry>> watch(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    Duration? throttle = const Duration(milliseconds: 30),
    Iterable<_is.Table>? alsoTriggerOnTables,
  }) {
    return session.db.watch<LibraryEntry>(
      where: where?.call(LibraryEntry.t),
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      limit: limit,
      offset: offset,
      throttle: throttle,
      alsoTriggerOnTables: alsoTriggerOnTables,
    );
  }

  /// Returns the first matching [LibraryEntry] matching the given query parameters.
  ///
  /// Use [where] to specify which items to include in the return value.
  /// If none is specified, all items will be returned.
  ///
  /// To specify the order use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// [offset] defines how many items to skip, after which the next one will be picked.
  ///
  /// ```dart
  /// var youngestPerson = await Persons.db.findFirstRow(
  ///   session,
  ///   where: (t) => t.lastName.equals('Jones'),
  ///   orderBy: (t) => t.age,
  /// );
  /// ```
  Future<LibraryEntry?> findFirstRow(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    int? offset,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findFirstRow<LibraryEntry>(
      where: where?.call(LibraryEntry.t),
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Finds a single [LibraryEntry] by its [id] or null if no such row exists.
  Future<LibraryEntry?> findById(
    _is.DatabaseSession session,
    int id, {
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findById<LibraryEntry>(
      id,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Inserts all [LibraryEntry]s in the list and returns the inserted rows.
  ///
  /// The returned [LibraryEntry]s will have their `id` fields set.
  ///
  /// This is an atomic operation, meaning that if one of the rows fails to
  /// insert, none of the rows will be inserted.
  ///
  /// If [ignoreConflicts] is set to `true`, rows that conflict with existing
  /// rows are silently skipped, and only the successfully inserted rows are
  /// returned.
  ///
  /// If [noReturn] is set to `true`, the inserted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> insert(
    _is.DatabaseSession session,
    List<LibraryEntry> rows, {
    _is.Transaction? transaction,
    bool ignoreConflicts = false,
    bool noReturn = false,
  }) async {
    return session.db.insert<LibraryEntry>(
      rows,
      transaction: transaction,
      ignoreConflicts: ignoreConflicts,
      noReturn: noReturn,
    );
  }

  /// Inserts a single [LibraryEntry] and returns the inserted row.
  ///
  /// The returned [LibraryEntry] will have its `id` field set.
  Future<LibraryEntry> insertRow(
    _is.DatabaseSession session,
    LibraryEntry row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.insertRow<LibraryEntry>(row, transaction: transaction);
  }

  /// Upserts all [LibraryEntry]s in the list and returns the resulting rows.
  ///
  /// If a row conflicts on the given [conflictColumns], the existing row is
  /// updated with the new values. Otherwise, a new row is inserted.
  ///
  /// If [updateColumns] is provided, only those columns will be updated on
  /// conflict. If null, all non-conflict, non-id columns are updated.
  ///
  /// If [updateWhere] is provided, the update only applies to rows matching the
  /// given expression. Conflicting rows that don't match are skipped and not
  /// returned, so the resulting list may be shorter than [rows].
  ///
  /// The returned [LibraryEntry]s will have their `id` fields set.
  ///
  /// This is an atomic operation, meaning that if one of the rows fails,
  /// none of the rows will be affected.
  ///
  /// If [noReturn] is set to `true`, the resulting rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> upsert(
    _is.DatabaseSession session,
    List<LibraryEntry> rows, {
    required _is.ColumnSelections<LibraryEntryTable> conflictColumns,
    _is.ColumnSelections<LibraryEntryTable>? updateColumns,
    _is.WhereExpressionBuilder<LibraryEntryTable>? updateWhere,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.upsert<LibraryEntry>(
      rows,
      conflictColumns: conflictColumns(LibraryEntry.t),
      updateColumns: updateColumns?.call(LibraryEntry.t),
      updateWhere: updateWhere?.call(LibraryEntry.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Upserts a single [LibraryEntry] and returns the resulting row.
  ///
  /// If the row conflicts on the given [conflictColumns], the existing row is
  /// updated. Otherwise, a new row is inserted.
  ///
  /// If [updateColumns] is provided, only those columns will be updated on
  /// conflict. If null, all non-conflict, non-id columns are updated.
  ///
  /// If [updateWhere] is provided, the update only applies when the existing
  /// row matches the expression. Returns `null` if no row was affected — for
  /// example when [updateWhere] does not match the conflicting row.
  ///
  /// The returned [LibraryEntry] will have its `id` field set.
  Future<LibraryEntry?> upsertRow(
    _is.DatabaseSession session,
    LibraryEntry row, {
    required _is.ColumnSelections<LibraryEntryTable> conflictColumns,
    _is.ColumnSelections<LibraryEntryTable>? updateColumns,
    _is.WhereExpressionBuilder<LibraryEntryTable>? updateWhere,
    _is.Transaction? transaction,
  }) async {
    return session.db.upsertRow<LibraryEntry>(
      row,
      conflictColumns: conflictColumns(LibraryEntry.t),
      updateColumns: updateColumns?.call(LibraryEntry.t),
      updateWhere: updateWhere?.call(LibraryEntry.t),
      transaction: transaction,
    );
  }

  /// Updates all [LibraryEntry]s in the list and returns the updated rows. If
  /// [columns] is provided, only those columns will be updated. Defaults to
  /// all columns.
  /// This is an atomic operation, meaning that if one of the rows fails to
  /// update, none of the rows will be updated.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> update(
    _is.DatabaseSession session,
    List<LibraryEntry> rows, {
    _is.ColumnSelections<LibraryEntryTable>? columns,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.update<LibraryEntry>(
      rows,
      columns: columns?.call(LibraryEntry.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Updates a single [LibraryEntry]. The row needs to have its id set.
  /// Optionally, a list of [columns] can be provided to only update those
  /// columns. Defaults to all columns.
  Future<LibraryEntry> updateRow(
    _is.DatabaseSession session,
    LibraryEntry row, {
    _is.ColumnSelections<LibraryEntryTable>? columns,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateRow<LibraryEntry>(
      row,
      columns: columns?.call(LibraryEntry.t),
      transaction: transaction,
    );
  }

  /// Updates a single [LibraryEntry] by its [id] with the specified [columnValues].
  /// Returns the updated row or null if no row with the given id exists.
  Future<LibraryEntry?> updateById(
    _is.DatabaseSession session,
    int id, {
    required _is.ColumnValueListBuilder<LibraryEntryUpdateTable> columnValues,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateById<LibraryEntry>(
      id,
      columnValues: columnValues(LibraryEntry.t.updateTable),
      transaction: transaction,
    );
  }

  /// Updates all [LibraryEntry]s matching the [where] expression with the specified [columnValues].
  /// Returns the list of updated rows.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> updateWhere(
    _is.DatabaseSession session, {
    required _is.ColumnValueListBuilder<LibraryEntryUpdateTable> columnValues,
    required _is.WhereExpressionBuilder<LibraryEntryTable> where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.updateWhere<LibraryEntry>(
      columnValues: columnValues(LibraryEntry.t.updateTable),
      where: where(LibraryEntry.t),
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes all [LibraryEntry]s in the list and returns the deleted rows.
  ///
  /// To specify the order of the returned rows use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// This is an atomic operation, meaning that if one of the rows fail to
  /// be deleted, none of the rows will be deleted.
  ///
  /// If [noReturn] is set to `true`, the deleted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> delete(
    _is.DatabaseSession session,
    List<LibraryEntry> rows, {
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.delete<LibraryEntry>(
      rows,
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes a single [LibraryEntry].
  Future<LibraryEntry> deleteRow(
    _is.DatabaseSession session,
    LibraryEntry row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.deleteRow<LibraryEntry>(row, transaction: transaction);
  }

  /// Deletes all rows matching the [where] expression.
  ///
  /// To specify the order of the returned rows use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// If [noReturn] is set to `true`, the deleted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<LibraryEntry>> deleteWhere(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<LibraryEntryTable> where,
    _is.OrderByBuilder<LibraryEntryTable>? orderBy,
    _is.OrderByListBuilder<LibraryEntryTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.deleteWhere<LibraryEntry>(
      where: where(LibraryEntry.t),
      orderBy: orderBy?.call(LibraryEntry.t),
      orderByList: orderByList?.call(LibraryEntry.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Counts the number of rows matching the [where] expression. If omitted,
  /// will return the count of all rows in the table.
  Future<int> count(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<LibraryEntryTable>? where,
    int? limit,
    _is.Transaction? transaction,
  }) async {
    return session.db.count<LibraryEntry>(
      where: where?.call(LibraryEntry.t),
      limit: limit,
      transaction: transaction,
    );
  }

  /// Acquires row-level locks on [LibraryEntry] rows matching the [where] expression.
  Future<void> lockRows(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<LibraryEntryTable> where,
    required _is.LockMode lockMode,
    required _is.Transaction transaction,
    _is.LockBehavior lockBehavior = _is.LockBehavior.wait,
  }) async {
    return session.db.lockRows<LibraryEntry>(
      where: where(LibraryEntry.t),
      lockMode: lockMode,
      lockBehavior: lockBehavior,
      transaction: transaction,
    );
  }
}
