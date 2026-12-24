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

abstract class SaveRecord
    implements _is.TableRow<int?>, _is.ProtocolSerialization {
  SaveRecord._({
    this.id,
    required this.ownerKey,
    required this.revision,
    this.parent,
    required this.digest,
    required this.createdAt,
    required this.byteCount,
    required this.fileCount,
    required this.status,
  });

  factory SaveRecord({
    int? id,
    required String ownerKey,
    required String revision,
    String? parent,
    required String digest,
    required DateTime createdAt,
    required int byteCount,
    required int fileCount,
    required String status,
  }) = _SaveRecordImpl;

  factory SaveRecord.fromJson(Map<String, dynamic> jsonSerialization) {
    return SaveRecord(
      id: jsonSerialization['id'] as int?,
      ownerKey: jsonSerialization['ownerKey'] as String,
      revision: jsonSerialization['revision'] as String,
      parent: jsonSerialization['parent'] as String?,
      digest: jsonSerialization['digest'] as String,
      createdAt: _is.DateTimeJsonExtension.fromJson(
        jsonSerialization['createdAt'],
      ),
      byteCount: jsonSerialization['byteCount'] as int,
      fileCount: jsonSerialization['fileCount'] as int,
      status: jsonSerialization['status'] as String,
    );
  }

  static final t = SaveRecordTable();

  static const db = SaveRecordRepository._();

  @override
  int? id;

  String ownerKey;

  String revision;

  String? parent;

  String digest;

  DateTime createdAt;

  int byteCount;

  int fileCount;

  String status;

  @override
  _is.Table<int?> get table => t;

  /// Returns a shallow copy of this [SaveRecord]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  SaveRecord copyWith({
    int? id,
    String? ownerKey,
    String? revision,
    String? parent,
    String? digest,
    DateTime? createdAt,
    int? byteCount,
    int? fileCount,
    String? status,
  });
  @override
  Map<String, dynamic> toJson() {
    return {
      '__className__': 'SaveRecord',
      if (id != null) 'id': id,
      'ownerKey': ownerKey,
      'revision': revision,
      if (parent != null) 'parent': parent,
      'digest': digest,
      'createdAt': createdAt.toJson(),
      'byteCount': byteCount,
      'fileCount': fileCount,
      'status': status,
    };
  }

  @override
  Map<String, dynamic> toJsonForProtocol() {
    return {};
  }

  static SaveRecordInclude include() {
    return SaveRecordInclude._();
  }

  static SaveRecordIncludeList includeList({
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    SaveRecordInclude? include,
  }) {
    return SaveRecordIncludeList._(
      where: where,
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      include: include,
    );
  }

  @override
  String toString() {
    return _is.SerializationManager.encode(this);
  }
}

class _Undefined {}

class _SaveRecordImpl extends SaveRecord {
  _SaveRecordImpl({
    int? id,
    required String ownerKey,
    required String revision,
    String? parent,
    required String digest,
    required DateTime createdAt,
    required int byteCount,
    required int fileCount,
    required String status,
  }) : super._(
         id: id,
         ownerKey: ownerKey,
         revision: revision,
         parent: parent,
         digest: digest,
         createdAt: createdAt,
         byteCount: byteCount,
         fileCount: fileCount,
         status: status,
       );

  /// Returns a shallow copy of this [SaveRecord]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  @override
  SaveRecord copyWith({
    Object? id = _Undefined,
    String? ownerKey,
    String? revision,
    Object? parent = _Undefined,
    String? digest,
    DateTime? createdAt,
    int? byteCount,
    int? fileCount,
    String? status,
  }) {
    return SaveRecord(
      id: id is int? ? id : this.id,
      ownerKey: ownerKey ?? this.ownerKey,
      revision: revision ?? this.revision,
      parent: parent is String? ? parent : this.parent,
      digest: digest ?? this.digest,
      createdAt: createdAt ?? this.createdAt,
      byteCount: byteCount ?? this.byteCount,
      fileCount: fileCount ?? this.fileCount,
      status: status ?? this.status,
    );
  }
}

class SaveRecordUpdateTable extends _is.UpdateTable<SaveRecordTable> {
  SaveRecordUpdateTable(super.table);

  _is.ColumnValue<String, String> ownerKey(String value) =>
      _is.ColumnValue(table.ownerKey, value);

  _is.ColumnValue<String, String> revision(String value) =>
      _is.ColumnValue(table.revision, value);

  _is.ColumnValue<String, String> parent(String? value) =>
      _is.ColumnValue(table.parent, value);

  _is.ColumnValue<String, String> digest(String value) =>
      _is.ColumnValue(table.digest, value);

  _is.ColumnValue<DateTime, DateTime> createdAt(DateTime value) =>
      _is.ColumnValue(table.createdAt, value);

  _is.ColumnValue<int, int> byteCount(int value) =>
      _is.ColumnValue(table.byteCount, value);

  _is.ColumnValue<int, int> fileCount(int value) =>
      _is.ColumnValue(table.fileCount, value);

  _is.ColumnValue<String, String> status(String value) =>
      _is.ColumnValue(table.status, value);
}

class SaveRecordTable extends _is.Table<int?> {
  SaveRecordTable({super.tableRelation}) : super(tableName: 'save_record') {
    updateTable = SaveRecordUpdateTable(this);
    ownerKey = _is.ColumnString('ownerKey', this);
    revision = _is.ColumnString('revision', this);
    parent = _is.ColumnString('parent', this);
    digest = _is.ColumnString('digest', this);
    createdAt = _is.ColumnDateTime('createdAt', this);
    byteCount = _is.ColumnInt('byteCount', this);
    fileCount = _is.ColumnInt('fileCount', this);
    status = _is.ColumnString('status', this);
  }

  late final SaveRecordUpdateTable updateTable;

  late final _is.ColumnString ownerKey;

  late final _is.ColumnString revision;

  late final _is.ColumnString parent;

  late final _is.ColumnString digest;

  late final _is.ColumnDateTime createdAt;

  late final _is.ColumnInt byteCount;

  late final _is.ColumnInt fileCount;

  late final _is.ColumnString status;

  @override
  List<_is.Column> get columns => [
    id,
    ownerKey,
    revision,
    parent,
    digest,
    createdAt,
    byteCount,
    fileCount,
    status,
  ];
}

class SaveRecordInclude extends _is.IncludeObject {
  SaveRecordInclude._();

  @override
  Map<String, _is.Include?> get includes => {};

  @override
  _is.Table<int?> get table => SaveRecord.t;
}

class SaveRecordIncludeList extends _is.IncludeList {
  SaveRecordIncludeList._({
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    super.limit,
    super.offset,
    super.orderBy,
    super.orderByList,
    super.include,
  }) {
    super.where = where?.call(SaveRecord.t);
  }

  @override
  Map<String, _is.Include?> get includes => include?.includes ?? {};

  @override
  _is.Table<int?> get table => SaveRecord.t;
}

class SaveRecordRepository {
  const SaveRecordRepository._();

  /// Returns a list of [SaveRecord]s matching the given query parameters.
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
  Future<List<SaveRecord>> find(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.find<SaveRecord>(
      where: where?.call(SaveRecord.t),
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      limit: limit,
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Emits [SaveRecord]s matching the given query parameters every time the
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
  /// to that set. Pass [Table] instances such as `SaveRecord.t`.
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
  _ida.Stream<List<SaveRecord>> watch(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    Duration? throttle = const Duration(milliseconds: 30),
    Iterable<_is.Table>? alsoTriggerOnTables,
  }) {
    return session.db.watch<SaveRecord>(
      where: where?.call(SaveRecord.t),
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      limit: limit,
      offset: offset,
      throttle: throttle,
      alsoTriggerOnTables: alsoTriggerOnTables,
    );
  }

  /// Returns the first matching [SaveRecord] matching the given query parameters.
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
  Future<SaveRecord?> findFirstRow(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    int? offset,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findFirstRow<SaveRecord>(
      where: where?.call(SaveRecord.t),
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Finds a single [SaveRecord] by its [id] or null if no such row exists.
  Future<SaveRecord?> findById(
    _is.DatabaseSession session,
    int id, {
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findById<SaveRecord>(
      id,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Inserts all [SaveRecord]s in the list and returns the inserted rows.
  ///
  /// The returned [SaveRecord]s will have their `id` fields set.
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
  Future<List<SaveRecord>> insert(
    _is.DatabaseSession session,
    List<SaveRecord> rows, {
    _is.Transaction? transaction,
    bool ignoreConflicts = false,
    bool noReturn = false,
  }) async {
    return session.db.insert<SaveRecord>(
      rows,
      transaction: transaction,
      ignoreConflicts: ignoreConflicts,
      noReturn: noReturn,
    );
  }

  /// Inserts a single [SaveRecord] and returns the inserted row.
  ///
  /// The returned [SaveRecord] will have its `id` field set.
  Future<SaveRecord> insertRow(
    _is.DatabaseSession session,
    SaveRecord row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.insertRow<SaveRecord>(row, transaction: transaction);
  }

  /// Upserts all [SaveRecord]s in the list and returns the resulting rows.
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
  /// The returned [SaveRecord]s will have their `id` fields set.
  ///
  /// This is an atomic operation, meaning that if one of the rows fails,
  /// none of the rows will be affected.
  ///
  /// If [noReturn] is set to `true`, the resulting rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveRecord>> upsert(
    _is.DatabaseSession session,
    List<SaveRecord> rows, {
    required _is.ColumnSelections<SaveRecordTable> conflictColumns,
    _is.ColumnSelections<SaveRecordTable>? updateColumns,
    _is.WhereExpressionBuilder<SaveRecordTable>? updateWhere,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.upsert<SaveRecord>(
      rows,
      conflictColumns: conflictColumns(SaveRecord.t),
      updateColumns: updateColumns?.call(SaveRecord.t),
      updateWhere: updateWhere?.call(SaveRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Upserts a single [SaveRecord] and returns the resulting row.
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
  /// The returned [SaveRecord] will have its `id` field set.
  Future<SaveRecord?> upsertRow(
    _is.DatabaseSession session,
    SaveRecord row, {
    required _is.ColumnSelections<SaveRecordTable> conflictColumns,
    _is.ColumnSelections<SaveRecordTable>? updateColumns,
    _is.WhereExpressionBuilder<SaveRecordTable>? updateWhere,
    _is.Transaction? transaction,
  }) async {
    return session.db.upsertRow<SaveRecord>(
      row,
      conflictColumns: conflictColumns(SaveRecord.t),
      updateColumns: updateColumns?.call(SaveRecord.t),
      updateWhere: updateWhere?.call(SaveRecord.t),
      transaction: transaction,
    );
  }

  /// Updates all [SaveRecord]s in the list and returns the updated rows. If
  /// [columns] is provided, only those columns will be updated. Defaults to
  /// all columns.
  /// This is an atomic operation, meaning that if one of the rows fails to
  /// update, none of the rows will be updated.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveRecord>> update(
    _is.DatabaseSession session,
    List<SaveRecord> rows, {
    _is.ColumnSelections<SaveRecordTable>? columns,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.update<SaveRecord>(
      rows,
      columns: columns?.call(SaveRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Updates a single [SaveRecord]. The row needs to have its id set.
  /// Optionally, a list of [columns] can be provided to only update those
  /// columns. Defaults to all columns.
  Future<SaveRecord> updateRow(
    _is.DatabaseSession session,
    SaveRecord row, {
    _is.ColumnSelections<SaveRecordTable>? columns,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateRow<SaveRecord>(
      row,
      columns: columns?.call(SaveRecord.t),
      transaction: transaction,
    );
  }

  /// Updates a single [SaveRecord] by its [id] with the specified [columnValues].
  /// Returns the updated row or null if no row with the given id exists.
  Future<SaveRecord?> updateById(
    _is.DatabaseSession session,
    int id, {
    required _is.ColumnValueListBuilder<SaveRecordUpdateTable> columnValues,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateById<SaveRecord>(
      id,
      columnValues: columnValues(SaveRecord.t.updateTable),
      transaction: transaction,
    );
  }

  /// Updates all [SaveRecord]s matching the [where] expression with the specified [columnValues].
  /// Returns the list of updated rows.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveRecord>> updateWhere(
    _is.DatabaseSession session, {
    required _is.ColumnValueListBuilder<SaveRecordUpdateTable> columnValues,
    required _is.WhereExpressionBuilder<SaveRecordTable> where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.updateWhere<SaveRecord>(
      columnValues: columnValues(SaveRecord.t.updateTable),
      where: where(SaveRecord.t),
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes all [SaveRecord]s in the list and returns the deleted rows.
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
  Future<List<SaveRecord>> delete(
    _is.DatabaseSession session,
    List<SaveRecord> rows, {
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.delete<SaveRecord>(
      rows,
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes a single [SaveRecord].
  Future<SaveRecord> deleteRow(
    _is.DatabaseSession session,
    SaveRecord row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.deleteRow<SaveRecord>(row, transaction: transaction);
  }

  /// Deletes all rows matching the [where] expression.
  ///
  /// To specify the order of the returned rows use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// If [noReturn] is set to `true`, the deleted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveRecord>> deleteWhere(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<SaveRecordTable> where,
    _is.OrderByBuilder<SaveRecordTable>? orderBy,
    _is.OrderByListBuilder<SaveRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.deleteWhere<SaveRecord>(
      where: where(SaveRecord.t),
      orderBy: orderBy?.call(SaveRecord.t),
      orderByList: orderByList?.call(SaveRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Counts the number of rows matching the [where] expression. If omitted,
  /// will return the count of all rows in the table.
  Future<int> count(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveRecordTable>? where,
    int? limit,
    _is.Transaction? transaction,
  }) async {
    return session.db.count<SaveRecord>(
      where: where?.call(SaveRecord.t),
      limit: limit,
      transaction: transaction,
    );
  }

  /// Acquires row-level locks on [SaveRecord] rows matching the [where] expression.
  Future<void> lockRows(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<SaveRecordTable> where,
    required _is.LockMode lockMode,
    required _is.Transaction transaction,
    _is.LockBehavior lockBehavior = _is.LockBehavior.wait,
  }) async {
    return session.db.lockRows<SaveRecord>(
      where: where(SaveRecord.t),
      lockMode: lockMode,
      lockBehavior: lockBehavior,
      transaction: transaction,
    );
  }
}
