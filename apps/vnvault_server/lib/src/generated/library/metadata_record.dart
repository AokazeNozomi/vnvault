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

abstract class MetadataRecord
    implements _is.TableRow<int?>, _is.ProtocolSerialization {
  MetadataRecord._({
    this.id,
    required this.vndbId,
    required this.payload,
    required this.refreshed,
  });

  factory MetadataRecord({
    int? id,
    required String vndbId,
    required String payload,
    required DateTime refreshed,
  }) = _MetadataRecordImpl;

  factory MetadataRecord.fromJson(Map<String, dynamic> jsonSerialization) {
    return MetadataRecord(
      id: jsonSerialization['id'] as int?,
      vndbId: jsonSerialization['vndbId'] as String,
      payload: jsonSerialization['payload'] as String,
      refreshed: _is.DateTimeJsonExtension.fromJson(
        jsonSerialization['refreshed'],
      ),
    );
  }

  static final t = MetadataRecordTable();

  static const db = MetadataRecordRepository._();

  @override
  int? id;

  String vndbId;

  String payload;

  DateTime refreshed;

  @override
  _is.Table<int?> get table => t;

  /// Returns a shallow copy of this [MetadataRecord]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  MetadataRecord copyWith({
    int? id,
    String? vndbId,
    String? payload,
    DateTime? refreshed,
  });
  @override
  Map<String, dynamic> toJson() {
    return {
      '__className__': 'MetadataRecord',
      if (id != null) 'id': id,
      'vndbId': vndbId,
      'payload': payload,
      'refreshed': refreshed.toJson(),
    };
  }

  @override
  Map<String, dynamic> toJsonForProtocol() {
    return {};
  }

  static MetadataRecordInclude include() {
    return MetadataRecordInclude._();
  }

  static MetadataRecordIncludeList includeList({
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    MetadataRecordInclude? include,
  }) {
    return MetadataRecordIncludeList._(
      where: where,
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      include: include,
    );
  }

  @override
  String toString() {
    return _is.SerializationManager.encode(this);
  }
}

class _Undefined {}

class _MetadataRecordImpl extends MetadataRecord {
  _MetadataRecordImpl({
    int? id,
    required String vndbId,
    required String payload,
    required DateTime refreshed,
  }) : super._(id: id, vndbId: vndbId, payload: payload, refreshed: refreshed);

  /// Returns a shallow copy of this [MetadataRecord]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  @override
  MetadataRecord copyWith({
    Object? id = _Undefined,
    String? vndbId,
    String? payload,
    DateTime? refreshed,
  }) {
    return MetadataRecord(
      id: id is int? ? id : this.id,
      vndbId: vndbId ?? this.vndbId,
      payload: payload ?? this.payload,
      refreshed: refreshed ?? this.refreshed,
    );
  }
}

class MetadataRecordUpdateTable extends _is.UpdateTable<MetadataRecordTable> {
  MetadataRecordUpdateTable(super.table);

  _is.ColumnValue<String, String> vndbId(String value) =>
      _is.ColumnValue(table.vndbId, value);

  _is.ColumnValue<String, String> payload(String value) =>
      _is.ColumnValue(table.payload, value);

  _is.ColumnValue<DateTime, DateTime> refreshed(DateTime value) =>
      _is.ColumnValue(table.refreshed, value);
}

class MetadataRecordTable extends _is.Table<int?> {
  MetadataRecordTable({super.tableRelation})
    : super(tableName: 'metadata_record') {
    updateTable = MetadataRecordUpdateTable(this);
    vndbId = _is.ColumnString('vndbId', this);
    payload = _is.ColumnString('payload', this);
    refreshed = _is.ColumnDateTime('refreshed', this);
  }

  late final MetadataRecordUpdateTable updateTable;

  late final _is.ColumnString vndbId;

  late final _is.ColumnString payload;

  late final _is.ColumnDateTime refreshed;

  @override
  List<_is.Column> get columns => [id, vndbId, payload, refreshed];
}

class MetadataRecordInclude extends _is.IncludeObject {
  MetadataRecordInclude._();

  @override
  Map<String, _is.Include?> get includes => {};

  @override
  _is.Table<int?> get table => MetadataRecord.t;
}

class MetadataRecordIncludeList extends _is.IncludeList {
  MetadataRecordIncludeList._({
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    super.limit,
    super.offset,
    super.orderBy,
    super.orderByList,
    super.include,
  }) {
    super.where = where?.call(MetadataRecord.t);
  }

  @override
  Map<String, _is.Include?> get includes => include?.includes ?? {};

  @override
  _is.Table<int?> get table => MetadataRecord.t;
}

class MetadataRecordRepository {
  const MetadataRecordRepository._();

  /// Returns a list of [MetadataRecord]s matching the given query parameters.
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
  Future<List<MetadataRecord>> find(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.find<MetadataRecord>(
      where: where?.call(MetadataRecord.t),
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      limit: limit,
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Emits [MetadataRecord]s matching the given query parameters every time the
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
  /// to that set. Pass [Table] instances such as `MetadataRecord.t`.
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
  _ida.Stream<List<MetadataRecord>> watch(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    Duration? throttle = const Duration(milliseconds: 30),
    Iterable<_is.Table>? alsoTriggerOnTables,
  }) {
    return session.db.watch<MetadataRecord>(
      where: where?.call(MetadataRecord.t),
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      limit: limit,
      offset: offset,
      throttle: throttle,
      alsoTriggerOnTables: alsoTriggerOnTables,
    );
  }

  /// Returns the first matching [MetadataRecord] matching the given query parameters.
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
  Future<MetadataRecord?> findFirstRow(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    int? offset,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findFirstRow<MetadataRecord>(
      where: where?.call(MetadataRecord.t),
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Finds a single [MetadataRecord] by its [id] or null if no such row exists.
  Future<MetadataRecord?> findById(
    _is.DatabaseSession session,
    int id, {
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findById<MetadataRecord>(
      id,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Inserts all [MetadataRecord]s in the list and returns the inserted rows.
  ///
  /// The returned [MetadataRecord]s will have their `id` fields set.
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
  Future<List<MetadataRecord>> insert(
    _is.DatabaseSession session,
    List<MetadataRecord> rows, {
    _is.Transaction? transaction,
    bool ignoreConflicts = false,
    bool noReturn = false,
  }) async {
    return session.db.insert<MetadataRecord>(
      rows,
      transaction: transaction,
      ignoreConflicts: ignoreConflicts,
      noReturn: noReturn,
    );
  }

  /// Inserts a single [MetadataRecord] and returns the inserted row.
  ///
  /// The returned [MetadataRecord] will have its `id` field set.
  Future<MetadataRecord> insertRow(
    _is.DatabaseSession session,
    MetadataRecord row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.insertRow<MetadataRecord>(row, transaction: transaction);
  }

  /// Upserts all [MetadataRecord]s in the list and returns the resulting rows.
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
  /// The returned [MetadataRecord]s will have their `id` fields set.
  ///
  /// This is an atomic operation, meaning that if one of the rows fails,
  /// none of the rows will be affected.
  ///
  /// If [noReturn] is set to `true`, the resulting rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<MetadataRecord>> upsert(
    _is.DatabaseSession session,
    List<MetadataRecord> rows, {
    required _is.ColumnSelections<MetadataRecordTable> conflictColumns,
    _is.ColumnSelections<MetadataRecordTable>? updateColumns,
    _is.WhereExpressionBuilder<MetadataRecordTable>? updateWhere,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.upsert<MetadataRecord>(
      rows,
      conflictColumns: conflictColumns(MetadataRecord.t),
      updateColumns: updateColumns?.call(MetadataRecord.t),
      updateWhere: updateWhere?.call(MetadataRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Upserts a single [MetadataRecord] and returns the resulting row.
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
  /// The returned [MetadataRecord] will have its `id` field set.
  Future<MetadataRecord?> upsertRow(
    _is.DatabaseSession session,
    MetadataRecord row, {
    required _is.ColumnSelections<MetadataRecordTable> conflictColumns,
    _is.ColumnSelections<MetadataRecordTable>? updateColumns,
    _is.WhereExpressionBuilder<MetadataRecordTable>? updateWhere,
    _is.Transaction? transaction,
  }) async {
    return session.db.upsertRow<MetadataRecord>(
      row,
      conflictColumns: conflictColumns(MetadataRecord.t),
      updateColumns: updateColumns?.call(MetadataRecord.t),
      updateWhere: updateWhere?.call(MetadataRecord.t),
      transaction: transaction,
    );
  }

  /// Updates all [MetadataRecord]s in the list and returns the updated rows. If
  /// [columns] is provided, only those columns will be updated. Defaults to
  /// all columns.
  /// This is an atomic operation, meaning that if one of the rows fails to
  /// update, none of the rows will be updated.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<MetadataRecord>> update(
    _is.DatabaseSession session,
    List<MetadataRecord> rows, {
    _is.ColumnSelections<MetadataRecordTable>? columns,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.update<MetadataRecord>(
      rows,
      columns: columns?.call(MetadataRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Updates a single [MetadataRecord]. The row needs to have its id set.
  /// Optionally, a list of [columns] can be provided to only update those
  /// columns. Defaults to all columns.
  Future<MetadataRecord> updateRow(
    _is.DatabaseSession session,
    MetadataRecord row, {
    _is.ColumnSelections<MetadataRecordTable>? columns,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateRow<MetadataRecord>(
      row,
      columns: columns?.call(MetadataRecord.t),
      transaction: transaction,
    );
  }

  /// Updates a single [MetadataRecord] by its [id] with the specified [columnValues].
  /// Returns the updated row or null if no row with the given id exists.
  Future<MetadataRecord?> updateById(
    _is.DatabaseSession session,
    int id, {
    required _is.ColumnValueListBuilder<MetadataRecordUpdateTable> columnValues,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateById<MetadataRecord>(
      id,
      columnValues: columnValues(MetadataRecord.t.updateTable),
      transaction: transaction,
    );
  }

  /// Updates all [MetadataRecord]s matching the [where] expression with the specified [columnValues].
  /// Returns the list of updated rows.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<MetadataRecord>> updateWhere(
    _is.DatabaseSession session, {
    required _is.ColumnValueListBuilder<MetadataRecordUpdateTable> columnValues,
    required _is.WhereExpressionBuilder<MetadataRecordTable> where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.updateWhere<MetadataRecord>(
      columnValues: columnValues(MetadataRecord.t.updateTable),
      where: where(MetadataRecord.t),
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes all [MetadataRecord]s in the list and returns the deleted rows.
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
  Future<List<MetadataRecord>> delete(
    _is.DatabaseSession session,
    List<MetadataRecord> rows, {
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.delete<MetadataRecord>(
      rows,
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes a single [MetadataRecord].
  Future<MetadataRecord> deleteRow(
    _is.DatabaseSession session,
    MetadataRecord row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.deleteRow<MetadataRecord>(row, transaction: transaction);
  }

  /// Deletes all rows matching the [where] expression.
  ///
  /// To specify the order of the returned rows use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// If [noReturn] is set to `true`, the deleted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<MetadataRecord>> deleteWhere(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<MetadataRecordTable> where,
    _is.OrderByBuilder<MetadataRecordTable>? orderBy,
    _is.OrderByListBuilder<MetadataRecordTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.deleteWhere<MetadataRecord>(
      where: where(MetadataRecord.t),
      orderBy: orderBy?.call(MetadataRecord.t),
      orderByList: orderByList?.call(MetadataRecord.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Counts the number of rows matching the [where] expression. If omitted,
  /// will return the count of all rows in the table.
  Future<int> count(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<MetadataRecordTable>? where,
    int? limit,
    _is.Transaction? transaction,
  }) async {
    return session.db.count<MetadataRecord>(
      where: where?.call(MetadataRecord.t),
      limit: limit,
      transaction: transaction,
    );
  }

  /// Acquires row-level locks on [MetadataRecord] rows matching the [where] expression.
  Future<void> lockRows(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<MetadataRecordTable> where,
    required _is.LockMode lockMode,
    required _is.Transaction transaction,
    _is.LockBehavior lockBehavior = _is.LockBehavior.wait,
  }) async {
    return session.db.lockRows<MetadataRecord>(
      where: where(MetadataRecord.t),
      lockMode: lockMode,
      lockBehavior: lockBehavior,
      transaction: transaction,
    );
  }
}
