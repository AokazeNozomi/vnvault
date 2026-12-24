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

abstract class SaveBlock
    implements _is.TableRow<int?>, _is.ProtocolSerialization {
  SaveBlock._({
    this.id,
    required this.revision,
    required this.blockNumber,
    required this.payload,
  });

  factory SaveBlock({
    int? id,
    required String revision,
    required int blockNumber,
    required String payload,
  }) = _SaveBlockImpl;

  factory SaveBlock.fromJson(Map<String, dynamic> jsonSerialization) {
    return SaveBlock(
      id: jsonSerialization['id'] as int?,
      revision: jsonSerialization['revision'] as String,
      blockNumber: jsonSerialization['blockNumber'] as int,
      payload: jsonSerialization['payload'] as String,
    );
  }

  static final t = SaveBlockTable();

  static const db = SaveBlockRepository._();

  @override
  int? id;

  String revision;

  int blockNumber;

  String payload;

  @override
  _is.Table<int?> get table => t;

  /// Returns a shallow copy of this [SaveBlock]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  SaveBlock copyWith({
    int? id,
    String? revision,
    int? blockNumber,
    String? payload,
  });
  @override
  Map<String, dynamic> toJson() {
    return {
      '__className__': 'SaveBlock',
      if (id != null) 'id': id,
      'revision': revision,
      'blockNumber': blockNumber,
      'payload': payload,
    };
  }

  @override
  Map<String, dynamic> toJsonForProtocol() {
    return {};
  }

  static SaveBlockInclude include() {
    return SaveBlockInclude._();
  }

  static SaveBlockIncludeList includeList({
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    SaveBlockInclude? include,
  }) {
    return SaveBlockIncludeList._(
      where: where,
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      include: include,
    );
  }

  @override
  String toString() {
    return _is.SerializationManager.encode(this);
  }
}

class _Undefined {}

class _SaveBlockImpl extends SaveBlock {
  _SaveBlockImpl({
    int? id,
    required String revision,
    required int blockNumber,
    required String payload,
  }) : super._(
         id: id,
         revision: revision,
         blockNumber: blockNumber,
         payload: payload,
       );

  /// Returns a shallow copy of this [SaveBlock]
  /// with some or all fields replaced by the given arguments.
  @_is.useResult
  @override
  SaveBlock copyWith({
    Object? id = _Undefined,
    String? revision,
    int? blockNumber,
    String? payload,
  }) {
    return SaveBlock(
      id: id is int? ? id : this.id,
      revision: revision ?? this.revision,
      blockNumber: blockNumber ?? this.blockNumber,
      payload: payload ?? this.payload,
    );
  }
}

class SaveBlockUpdateTable extends _is.UpdateTable<SaveBlockTable> {
  SaveBlockUpdateTable(super.table);

  _is.ColumnValue<String, String> revision(String value) =>
      _is.ColumnValue(table.revision, value);

  _is.ColumnValue<int, int> blockNumber(int value) =>
      _is.ColumnValue(table.blockNumber, value);

  _is.ColumnValue<String, String> payload(String value) =>
      _is.ColumnValue(table.payload, value);
}

class SaveBlockTable extends _is.Table<int?> {
  SaveBlockTable({super.tableRelation}) : super(tableName: 'save_block') {
    updateTable = SaveBlockUpdateTable(this);
    revision = _is.ColumnString('revision', this);
    blockNumber = _is.ColumnInt('blockNumber', this);
    payload = _is.ColumnString('payload', this);
  }

  late final SaveBlockUpdateTable updateTable;

  late final _is.ColumnString revision;

  late final _is.ColumnInt blockNumber;

  late final _is.ColumnString payload;

  @override
  List<_is.Column> get columns => [id, revision, blockNumber, payload];
}

class SaveBlockInclude extends _is.IncludeObject {
  SaveBlockInclude._();

  @override
  Map<String, _is.Include?> get includes => {};

  @override
  _is.Table<int?> get table => SaveBlock.t;
}

class SaveBlockIncludeList extends _is.IncludeList {
  SaveBlockIncludeList._({
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    super.limit,
    super.offset,
    super.orderBy,
    super.orderByList,
    super.include,
  }) {
    super.where = where?.call(SaveBlock.t);
  }

  @override
  Map<String, _is.Include?> get includes => include?.includes ?? {};

  @override
  _is.Table<int?> get table => SaveBlock.t;
}

class SaveBlockRepository {
  const SaveBlockRepository._();

  /// Returns a list of [SaveBlock]s matching the given query parameters.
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
  Future<List<SaveBlock>> find(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.find<SaveBlock>(
      where: where?.call(SaveBlock.t),
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      limit: limit,
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Emits [SaveBlock]s matching the given query parameters every time the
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
  /// to that set. Pass [Table] instances such as `SaveBlock.t`.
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
  _ida.Stream<List<SaveBlock>> watch(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    Duration? throttle = const Duration(milliseconds: 30),
    Iterable<_is.Table>? alsoTriggerOnTables,
  }) {
    return session.db.watch<SaveBlock>(
      where: where?.call(SaveBlock.t),
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      limit: limit,
      offset: offset,
      throttle: throttle,
      alsoTriggerOnTables: alsoTriggerOnTables,
    );
  }

  /// Returns the first matching [SaveBlock] matching the given query parameters.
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
  Future<SaveBlock?> findFirstRow(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    int? offset,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findFirstRow<SaveBlock>(
      where: where?.call(SaveBlock.t),
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      offset: offset,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Finds a single [SaveBlock] by its [id] or null if no such row exists.
  Future<SaveBlock?> findById(
    _is.DatabaseSession session,
    int id, {
    _is.Transaction? transaction,
    _is.LockMode? lockMode,
    _is.LockBehavior? lockBehavior,
  }) async {
    return session.db.findById<SaveBlock>(
      id,
      transaction: transaction,
      lockMode: lockMode,
      lockBehavior: lockBehavior,
    );
  }

  /// Inserts all [SaveBlock]s in the list and returns the inserted rows.
  ///
  /// The returned [SaveBlock]s will have their `id` fields set.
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
  Future<List<SaveBlock>> insert(
    _is.DatabaseSession session,
    List<SaveBlock> rows, {
    _is.Transaction? transaction,
    bool ignoreConflicts = false,
    bool noReturn = false,
  }) async {
    return session.db.insert<SaveBlock>(
      rows,
      transaction: transaction,
      ignoreConflicts: ignoreConflicts,
      noReturn: noReturn,
    );
  }

  /// Inserts a single [SaveBlock] and returns the inserted row.
  ///
  /// The returned [SaveBlock] will have its `id` field set.
  Future<SaveBlock> insertRow(
    _is.DatabaseSession session,
    SaveBlock row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.insertRow<SaveBlock>(row, transaction: transaction);
  }

  /// Upserts all [SaveBlock]s in the list and returns the resulting rows.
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
  /// The returned [SaveBlock]s will have their `id` fields set.
  ///
  /// This is an atomic operation, meaning that if one of the rows fails,
  /// none of the rows will be affected.
  ///
  /// If [noReturn] is set to `true`, the resulting rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveBlock>> upsert(
    _is.DatabaseSession session,
    List<SaveBlock> rows, {
    required _is.ColumnSelections<SaveBlockTable> conflictColumns,
    _is.ColumnSelections<SaveBlockTable>? updateColumns,
    _is.WhereExpressionBuilder<SaveBlockTable>? updateWhere,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.upsert<SaveBlock>(
      rows,
      conflictColumns: conflictColumns(SaveBlock.t),
      updateColumns: updateColumns?.call(SaveBlock.t),
      updateWhere: updateWhere?.call(SaveBlock.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Upserts a single [SaveBlock] and returns the resulting row.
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
  /// The returned [SaveBlock] will have its `id` field set.
  Future<SaveBlock?> upsertRow(
    _is.DatabaseSession session,
    SaveBlock row, {
    required _is.ColumnSelections<SaveBlockTable> conflictColumns,
    _is.ColumnSelections<SaveBlockTable>? updateColumns,
    _is.WhereExpressionBuilder<SaveBlockTable>? updateWhere,
    _is.Transaction? transaction,
  }) async {
    return session.db.upsertRow<SaveBlock>(
      row,
      conflictColumns: conflictColumns(SaveBlock.t),
      updateColumns: updateColumns?.call(SaveBlock.t),
      updateWhere: updateWhere?.call(SaveBlock.t),
      transaction: transaction,
    );
  }

  /// Updates all [SaveBlock]s in the list and returns the updated rows. If
  /// [columns] is provided, only those columns will be updated. Defaults to
  /// all columns.
  /// This is an atomic operation, meaning that if one of the rows fails to
  /// update, none of the rows will be updated.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveBlock>> update(
    _is.DatabaseSession session,
    List<SaveBlock> rows, {
    _is.ColumnSelections<SaveBlockTable>? columns,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.update<SaveBlock>(
      rows,
      columns: columns?.call(SaveBlock.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Updates a single [SaveBlock]. The row needs to have its id set.
  /// Optionally, a list of [columns] can be provided to only update those
  /// columns. Defaults to all columns.
  Future<SaveBlock> updateRow(
    _is.DatabaseSession session,
    SaveBlock row, {
    _is.ColumnSelections<SaveBlockTable>? columns,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateRow<SaveBlock>(
      row,
      columns: columns?.call(SaveBlock.t),
      transaction: transaction,
    );
  }

  /// Updates a single [SaveBlock] by its [id] with the specified [columnValues].
  /// Returns the updated row or null if no row with the given id exists.
  Future<SaveBlock?> updateById(
    _is.DatabaseSession session,
    int id, {
    required _is.ColumnValueListBuilder<SaveBlockUpdateTable> columnValues,
    _is.Transaction? transaction,
  }) async {
    return session.db.updateById<SaveBlock>(
      id,
      columnValues: columnValues(SaveBlock.t.updateTable),
      transaction: transaction,
    );
  }

  /// Updates all [SaveBlock]s matching the [where] expression with the specified [columnValues].
  /// Returns the list of updated rows.
  ///
  /// If [noReturn] is set to `true`, the updated rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveBlock>> updateWhere(
    _is.DatabaseSession session, {
    required _is.ColumnValueListBuilder<SaveBlockUpdateTable> columnValues,
    required _is.WhereExpressionBuilder<SaveBlockTable> where,
    int? limit,
    int? offset,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.updateWhere<SaveBlock>(
      columnValues: columnValues(SaveBlock.t.updateTable),
      where: where(SaveBlock.t),
      limit: limit,
      offset: offset,
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes all [SaveBlock]s in the list and returns the deleted rows.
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
  Future<List<SaveBlock>> delete(
    _is.DatabaseSession session,
    List<SaveBlock> rows, {
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.delete<SaveBlock>(
      rows,
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Deletes a single [SaveBlock].
  Future<SaveBlock> deleteRow(
    _is.DatabaseSession session,
    SaveBlock row, {
    _is.Transaction? transaction,
  }) async {
    return session.db.deleteRow<SaveBlock>(row, transaction: transaction);
  }

  /// Deletes all rows matching the [where] expression.
  ///
  /// To specify the order of the returned rows use [orderBy] or [orderByList]
  /// when sorting by multiple columns.
  ///
  /// If [noReturn] is set to `true`, the deleted rows are not read back from
  /// the database and an empty list is returned. This avoids the overhead of
  /// transferring and deserializing the rows when the result is not needed.
  Future<List<SaveBlock>> deleteWhere(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<SaveBlockTable> where,
    _is.OrderByBuilder<SaveBlockTable>? orderBy,
    _is.OrderByListBuilder<SaveBlockTable>? orderByList,
    _is.Transaction? transaction,
    bool noReturn = false,
  }) async {
    return session.db.deleteWhere<SaveBlock>(
      where: where(SaveBlock.t),
      orderBy: orderBy?.call(SaveBlock.t),
      orderByList: orderByList?.call(SaveBlock.t),
      transaction: transaction,
      noReturn: noReturn,
    );
  }

  /// Counts the number of rows matching the [where] expression. If omitted,
  /// will return the count of all rows in the table.
  Future<int> count(
    _is.DatabaseSession session, {
    _is.WhereExpressionBuilder<SaveBlockTable>? where,
    int? limit,
    _is.Transaction? transaction,
  }) async {
    return session.db.count<SaveBlock>(
      where: where?.call(SaveBlock.t),
      limit: limit,
      transaction: transaction,
    );
  }

  /// Acquires row-level locks on [SaveBlock] rows matching the [where] expression.
  Future<void> lockRows(
    _is.DatabaseSession session, {
    required _is.WhereExpressionBuilder<SaveBlockTable> where,
    required _is.LockMode lockMode,
    required _is.Transaction transaction,
    _is.LockBehavior lockBehavior = _is.LockBehavior.wait,
  }) async {
    return session.db.lockRows<SaveBlock>(
      where: where(SaveBlock.t),
      lockMode: lockMode,
      lockBehavior: lockBehavior,
      transaction: transaction,
    );
  }
}
