// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'work_repository_io.dart';

// ignore_for_file: type=lint
class $DownloadsTable extends Downloads
    with TableInfo<$DownloadsTable, Download> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DownloadsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _entryMeta = const VerificationMeta('entry');
  @override
  late final GeneratedColumn<int> entry = GeneratedColumn<int>(
    'entry',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _patchMeta = const VerificationMeta('patch');
  @override
  late final GeneratedColumn<String> patch = GeneratedColumn<String>(
    'patch',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pausedMeta = const VerificationMeta('paused');
  @override
  late final GeneratedColumn<bool> paused = GeneratedColumn<bool>(
    'paused',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("paused" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _saveRecoveryMeta = const VerificationMeta(
    'saveRecovery',
  );
  @override
  late final GeneratedColumn<bool> saveRecovery = GeneratedColumn<bool>(
    'save_recovery',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("save_recovery" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    entry,
    title,
    patch,
    paused,
    saveRecovery,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'downloads';
  @override
  VerificationContext validateIntegrity(
    Insertable<Download> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('entry')) {
      context.handle(
        _entryMeta,
        entry.isAcceptableOrUnknown(data['entry']!, _entryMeta),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('patch')) {
      context.handle(
        _patchMeta,
        patch.isAcceptableOrUnknown(data['patch']!, _patchMeta),
      );
    } else if (isInserting) {
      context.missing(_patchMeta);
    }
    if (data.containsKey('paused')) {
      context.handle(
        _pausedMeta,
        paused.isAcceptableOrUnknown(data['paused']!, _pausedMeta),
      );
    }
    if (data.containsKey('save_recovery')) {
      context.handle(
        _saveRecoveryMeta,
        saveRecovery.isAcceptableOrUnknown(
          data['save_recovery']!,
          _saveRecoveryMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {entry};
  @override
  Download map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Download(
      entry: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}entry'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      patch: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}patch'],
      )!,
      paused: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}paused'],
      )!,
      saveRecovery: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}save_recovery'],
      )!,
    );
  }

  @override
  $DownloadsTable createAlias(String alias) {
    return $DownloadsTable(attachedDatabase, alias);
  }
}

class Download extends DataClass implements Insertable<Download> {
  final int entry;
  final String title;
  final String patch;
  final bool paused;
  final bool saveRecovery;
  const Download({
    required this.entry,
    required this.title,
    required this.patch,
    required this.paused,
    required this.saveRecovery,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['entry'] = Variable<int>(entry);
    map['title'] = Variable<String>(title);
    map['patch'] = Variable<String>(patch);
    map['paused'] = Variable<bool>(paused);
    map['save_recovery'] = Variable<bool>(saveRecovery);
    return map;
  }

  DownloadsCompanion toCompanion(bool nullToAbsent) {
    return DownloadsCompanion(
      entry: Value(entry),
      title: Value(title),
      patch: Value(patch),
      paused: Value(paused),
      saveRecovery: Value(saveRecovery),
    );
  }

  factory Download.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Download(
      entry: serializer.fromJson<int>(json['entry']),
      title: serializer.fromJson<String>(json['title']),
      patch: serializer.fromJson<String>(json['patch']),
      paused: serializer.fromJson<bool>(json['paused']),
      saveRecovery: serializer.fromJson<bool>(json['saveRecovery']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'entry': serializer.toJson<int>(entry),
      'title': serializer.toJson<String>(title),
      'patch': serializer.toJson<String>(patch),
      'paused': serializer.toJson<bool>(paused),
      'saveRecovery': serializer.toJson<bool>(saveRecovery),
    };
  }

  Download copyWith({
    int? entry,
    String? title,
    String? patch,
    bool? paused,
    bool? saveRecovery,
  }) => Download(
    entry: entry ?? this.entry,
    title: title ?? this.title,
    patch: patch ?? this.patch,
    paused: paused ?? this.paused,
    saveRecovery: saveRecovery ?? this.saveRecovery,
  );
  Download copyWithCompanion(DownloadsCompanion data) {
    return Download(
      entry: data.entry.present ? data.entry.value : this.entry,
      title: data.title.present ? data.title.value : this.title,
      patch: data.patch.present ? data.patch.value : this.patch,
      paused: data.paused.present ? data.paused.value : this.paused,
      saveRecovery: data.saveRecovery.present
          ? data.saveRecovery.value
          : this.saveRecovery,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Download(')
          ..write('entry: $entry, ')
          ..write('title: $title, ')
          ..write('patch: $patch, ')
          ..write('paused: $paused, ')
          ..write('saveRecovery: $saveRecovery')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(entry, title, patch, paused, saveRecovery);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Download &&
          other.entry == this.entry &&
          other.title == this.title &&
          other.patch == this.patch &&
          other.paused == this.paused &&
          other.saveRecovery == this.saveRecovery);
}

class DownloadsCompanion extends UpdateCompanion<Download> {
  final Value<int> entry;
  final Value<String> title;
  final Value<String> patch;
  final Value<bool> paused;
  final Value<bool> saveRecovery;
  const DownloadsCompanion({
    this.entry = const Value.absent(),
    this.title = const Value.absent(),
    this.patch = const Value.absent(),
    this.paused = const Value.absent(),
    this.saveRecovery = const Value.absent(),
  });
  DownloadsCompanion.insert({
    this.entry = const Value.absent(),
    required String title,
    required String patch,
    this.paused = const Value.absent(),
    this.saveRecovery = const Value.absent(),
  }) : title = Value(title),
       patch = Value(patch);
  static Insertable<Download> custom({
    Expression<int>? entry,
    Expression<String>? title,
    Expression<String>? patch,
    Expression<bool>? paused,
    Expression<bool>? saveRecovery,
  }) {
    return RawValuesInsertable({
      if (entry != null) 'entry': entry,
      if (title != null) 'title': title,
      if (patch != null) 'patch': patch,
      if (paused != null) 'paused': paused,
      if (saveRecovery != null) 'save_recovery': saveRecovery,
    });
  }

  DownloadsCompanion copyWith({
    Value<int>? entry,
    Value<String>? title,
    Value<String>? patch,
    Value<bool>? paused,
    Value<bool>? saveRecovery,
  }) {
    return DownloadsCompanion(
      entry: entry ?? this.entry,
      title: title ?? this.title,
      patch: patch ?? this.patch,
      paused: paused ?? this.paused,
      saveRecovery: saveRecovery ?? this.saveRecovery,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (entry.present) {
      map['entry'] = Variable<int>(entry.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (patch.present) {
      map['patch'] = Variable<String>(patch.value);
    }
    if (paused.present) {
      map['paused'] = Variable<bool>(paused.value);
    }
    if (saveRecovery.present) {
      map['save_recovery'] = Variable<bool>(saveRecovery.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DownloadsCompanion(')
          ..write('entry: $entry, ')
          ..write('title: $title, ')
          ..write('patch: $patch, ')
          ..write('paused: $paused, ')
          ..write('saveRecovery: $saveRecovery')
          ..write(')'))
        .toString();
  }
}

abstract class _$WorkDatabase extends GeneratedDatabase {
  _$WorkDatabase(QueryExecutor e) : super(e);
  $WorkDatabaseManager get managers => $WorkDatabaseManager(this);
  late final $DownloadsTable downloads = $DownloadsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [downloads];
}

typedef $$DownloadsTableCreateCompanionBuilder = DownloadsCompanion Function({
  Value<int> entry,
  required String title,
  required String patch,
  Value<bool> paused,
  Value<bool> saveRecovery,
});
typedef $$DownloadsTableUpdateCompanionBuilder = DownloadsCompanion Function({
  Value<int> entry,
  Value<String> title,
  Value<String> patch,
  Value<bool> paused,
  Value<bool> saveRecovery,
});

class $$DownloadsTableFilterComposer
    extends Composer<_$WorkDatabase, $DownloadsTable> {
  $$DownloadsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get entry => $composableBuilder(
    column: $table.entry,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get patch => $composableBuilder(
    column: $table.patch,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get paused => $composableBuilder(
    column: $table.paused,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get saveRecovery => $composableBuilder(
    column: $table.saveRecovery,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DownloadsTableOrderingComposer
    extends Composer<_$WorkDatabase, $DownloadsTable> {
  $$DownloadsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get entry => $composableBuilder(
    column: $table.entry,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get patch => $composableBuilder(
    column: $table.patch,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get paused => $composableBuilder(
    column: $table.paused,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get saveRecovery => $composableBuilder(
    column: $table.saveRecovery,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DownloadsTableAnnotationComposer
    extends Composer<_$WorkDatabase, $DownloadsTable> {
  $$DownloadsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get entry =>
      $composableBuilder(column: $table.entry, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get patch =>
      $composableBuilder(column: $table.patch, builder: (column) => column);

  GeneratedColumn<bool> get paused =>
      $composableBuilder(column: $table.paused, builder: (column) => column);

  GeneratedColumn<bool> get saveRecovery => $composableBuilder(
    column: $table.saveRecovery,
    builder: (column) => column,
  );
}

class $$DownloadsTableTableManager
    extends
        RootTableManager<
          _$WorkDatabase,
          $DownloadsTable,
          Download,
          $$DownloadsTableFilterComposer,
          $$DownloadsTableOrderingComposer,
          $$DownloadsTableAnnotationComposer,
          $$DownloadsTableCreateCompanionBuilder,
          $$DownloadsTableUpdateCompanionBuilder,
          (Download, BaseReferences<_$WorkDatabase, $DownloadsTable, Download>),
          Download,
          PrefetchHooks Function()
        > {
  $$DownloadsTableTableManager(_$WorkDatabase db, $DownloadsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DownloadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DownloadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DownloadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> patch = const Value.absent(),
                Value<bool> paused = const Value.absent(),
                Value<bool> saveRecovery = const Value.absent(),
              }) => DownloadsCompanion(
                entry: entry,
                title: title,
                patch: patch,
                paused: paused,
                saveRecovery: saveRecovery,
              ),
          createCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                required String title,
                required String patch,
                Value<bool> paused = const Value.absent(),
                Value<bool> saveRecovery = const Value.absent(),
              }) => DownloadsCompanion.insert(
                entry: entry,
                title: title,
                patch: patch,
                paused: paused,
                saveRecovery: saveRecovery,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DownloadsTable, Download>(table),
                  BaseReferences<_$WorkDatabase, $DownloadsTable, Download>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DownloadsTableProcessedTableManager =
    ProcessedTableManager<
      _$WorkDatabase,
      $DownloadsTable,
      Download,
      $$DownloadsTableFilterComposer,
      $$DownloadsTableOrderingComposer,
      $$DownloadsTableAnnotationComposer,
      $$DownloadsTableCreateCompanionBuilder,
      $$DownloadsTableUpdateCompanionBuilder,
      (Download, BaseReferences<_$WorkDatabase, $DownloadsTable, Download>),
      Download,
      PrefetchHooks Function()
    >;

class $WorkDatabaseManager {
  final _$WorkDatabase _db;
  $WorkDatabaseManager(this._db);
  $$DownloadsTableTableManager get downloads =>
      $$DownloadsTableTableManager(_db, _db.downloads);
}

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(workDatabase)
final workDatabaseProvider = WorkDatabaseProvider._();

final class WorkDatabaseProvider
    extends $FunctionalProvider<WorkDatabase, WorkDatabase, WorkDatabase>
    with $Provider<WorkDatabase> {
  WorkDatabaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'workDatabaseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$workDatabaseHash();

  @$internal
  @override
  $ProviderElement<WorkDatabase> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WorkDatabase create(Ref ref) {
    return workDatabase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WorkDatabase value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WorkDatabase>(value),
    );
  }
}

String _$workDatabaseHash() => r'44369b35d2d9b703a68ece528a1f59c4d5ba9b5d';
