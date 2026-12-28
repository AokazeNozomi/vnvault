// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_workspace_database_io.dart';

// ignore_for_file: type=lint
class $LocalGamesTable extends LocalGames
    with TableInfo<$LocalGamesTable, LocalGame> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalGamesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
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
  static const VerificationMeta _folderPathMeta = const VerificationMeta(
    'folderPath',
  );
  @override
  late final GeneratedColumn<String> folderPath = GeneratedColumn<String>(
    'folder_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _executablePathMeta = const VerificationMeta(
    'executablePath',
  );
  @override
  late final GeneratedColumn<String> executablePath = GeneratedColumn<String>(
    'executable_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _coverPathMeta = const VerificationMeta(
    'coverPath',
  );
  @override
  late final GeneratedColumn<String> coverPath = GeneratedColumn<String>(
    'cover_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _steamAppIdMeta = const VerificationMeta(
    'steamAppId',
  );
  @override
  late final GeneratedColumn<int> steamAppId = GeneratedColumn<int>(
    'steam_app_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastPlayedAtMeta = const VerificationMeta(
    'lastPlayedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastPlayedAt = GeneratedColumn<DateTime>(
    'last_played_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    folderPath,
    executablePath,
    coverPath,
    steamAppId,
    addedAt,
    lastPlayedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_games';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalGame> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('folder_path')) {
      context.handle(
        _folderPathMeta,
        folderPath.isAcceptableOrUnknown(data['folder_path']!, _folderPathMeta),
      );
    } else if (isInserting) {
      context.missing(_folderPathMeta);
    }
    if (data.containsKey('executable_path')) {
      context.handle(
        _executablePathMeta,
        executablePath.isAcceptableOrUnknown(
          data['executable_path']!,
          _executablePathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_executablePathMeta);
    }
    if (data.containsKey('cover_path')) {
      context.handle(
        _coverPathMeta,
        coverPath.isAcceptableOrUnknown(data['cover_path']!, _coverPathMeta),
      );
    }
    if (data.containsKey('steam_app_id')) {
      context.handle(
        _steamAppIdMeta,
        steamAppId.isAcceptableOrUnknown(
          data['steam_app_id']!,
          _steamAppIdMeta,
        ),
      );
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    if (data.containsKey('last_played_at')) {
      context.handle(
        _lastPlayedAtMeta,
        lastPlayedAt.isAcceptableOrUnknown(
          data['last_played_at']!,
          _lastPlayedAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LocalGame map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalGame(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      folderPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder_path'],
      )!,
      executablePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}executable_path'],
      )!,
      coverPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cover_path'],
      ),
      steamAppId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}steam_app_id'],
      ),
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
      lastPlayedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_played_at'],
      ),
    );
  }

  @override
  $LocalGamesTable createAlias(String alias) {
    return $LocalGamesTable(attachedDatabase, alias);
  }
}

class LocalGame extends DataClass implements Insertable<LocalGame> {
  final int id;
  final String title;
  final String folderPath;
  final String executablePath;
  final String? coverPath;
  final int? steamAppId;
  final DateTime addedAt;
  final DateTime? lastPlayedAt;
  const LocalGame({
    required this.id,
    required this.title,
    required this.folderPath,
    required this.executablePath,
    this.coverPath,
    this.steamAppId,
    required this.addedAt,
    this.lastPlayedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['title'] = Variable<String>(title);
    map['folder_path'] = Variable<String>(folderPath);
    map['executable_path'] = Variable<String>(executablePath);
    if (!nullToAbsent || coverPath != null) {
      map['cover_path'] = Variable<String>(coverPath);
    }
    if (!nullToAbsent || steamAppId != null) {
      map['steam_app_id'] = Variable<int>(steamAppId);
    }
    map['added_at'] = Variable<DateTime>(addedAt);
    if (!nullToAbsent || lastPlayedAt != null) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt);
    }
    return map;
  }

  LocalGamesCompanion toCompanion(bool nullToAbsent) {
    return LocalGamesCompanion(
      id: Value(id),
      title: Value(title),
      folderPath: Value(folderPath),
      executablePath: Value(executablePath),
      coverPath: coverPath == null && nullToAbsent
          ? const Value.absent()
          : Value(coverPath),
      steamAppId: steamAppId == null && nullToAbsent
          ? const Value.absent()
          : Value(steamAppId),
      addedAt: Value(addedAt),
      lastPlayedAt: lastPlayedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastPlayedAt),
    );
  }

  factory LocalGame.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalGame(
      id: serializer.fromJson<int>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      folderPath: serializer.fromJson<String>(json['folderPath']),
      executablePath: serializer.fromJson<String>(json['executablePath']),
      coverPath: serializer.fromJson<String?>(json['coverPath']),
      steamAppId: serializer.fromJson<int?>(json['steamAppId']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
      lastPlayedAt: serializer.fromJson<DateTime?>(json['lastPlayedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'title': serializer.toJson<String>(title),
      'folderPath': serializer.toJson<String>(folderPath),
      'executablePath': serializer.toJson<String>(executablePath),
      'coverPath': serializer.toJson<String?>(coverPath),
      'steamAppId': serializer.toJson<int?>(steamAppId),
      'addedAt': serializer.toJson<DateTime>(addedAt),
      'lastPlayedAt': serializer.toJson<DateTime?>(lastPlayedAt),
    };
  }

  LocalGame copyWith({
    int? id,
    String? title,
    String? folderPath,
    String? executablePath,
    Value<String?> coverPath = const Value.absent(),
    Value<int?> steamAppId = const Value.absent(),
    DateTime? addedAt,
    Value<DateTime?> lastPlayedAt = const Value.absent(),
  }) => LocalGame(
    id: id ?? this.id,
    title: title ?? this.title,
    folderPath: folderPath ?? this.folderPath,
    executablePath: executablePath ?? this.executablePath,
    coverPath: coverPath.present ? coverPath.value : this.coverPath,
    steamAppId: steamAppId.present ? steamAppId.value : this.steamAppId,
    addedAt: addedAt ?? this.addedAt,
    lastPlayedAt: lastPlayedAt.present ? lastPlayedAt.value : this.lastPlayedAt,
  );
  LocalGame copyWithCompanion(LocalGamesCompanion data) {
    return LocalGame(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      folderPath: data.folderPath.present
          ? data.folderPath.value
          : this.folderPath,
      executablePath: data.executablePath.present
          ? data.executablePath.value
          : this.executablePath,
      coverPath: data.coverPath.present ? data.coverPath.value : this.coverPath,
      steamAppId: data.steamAppId.present
          ? data.steamAppId.value
          : this.steamAppId,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      lastPlayedAt: data.lastPlayedAt.present
          ? data.lastPlayedAt.value
          : this.lastPlayedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalGame(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('folderPath: $folderPath, ')
          ..write('executablePath: $executablePath, ')
          ..write('coverPath: $coverPath, ')
          ..write('steamAppId: $steamAppId, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastPlayedAt: $lastPlayedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    folderPath,
    executablePath,
    coverPath,
    steamAppId,
    addedAt,
    lastPlayedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalGame &&
          other.id == this.id &&
          other.title == this.title &&
          other.folderPath == this.folderPath &&
          other.executablePath == this.executablePath &&
          other.coverPath == this.coverPath &&
          other.steamAppId == this.steamAppId &&
          other.addedAt == this.addedAt &&
          other.lastPlayedAt == this.lastPlayedAt);
}

class LocalGamesCompanion extends UpdateCompanion<LocalGame> {
  final Value<int> id;
  final Value<String> title;
  final Value<String> folderPath;
  final Value<String> executablePath;
  final Value<String?> coverPath;
  final Value<int?> steamAppId;
  final Value<DateTime> addedAt;
  final Value<DateTime?> lastPlayedAt;
  const LocalGamesCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.folderPath = const Value.absent(),
    this.executablePath = const Value.absent(),
    this.coverPath = const Value.absent(),
    this.steamAppId = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
  });
  LocalGamesCompanion.insert({
    this.id = const Value.absent(),
    required String title,
    required String folderPath,
    required String executablePath,
    this.coverPath = const Value.absent(),
    this.steamAppId = const Value.absent(),
    required DateTime addedAt,
    this.lastPlayedAt = const Value.absent(),
  }) : title = Value(title),
       folderPath = Value(folderPath),
       executablePath = Value(executablePath),
       addedAt = Value(addedAt);
  static Insertable<LocalGame> custom({
    Expression<int>? id,
    Expression<String>? title,
    Expression<String>? folderPath,
    Expression<String>? executablePath,
    Expression<String>? coverPath,
    Expression<int>? steamAppId,
    Expression<DateTime>? addedAt,
    Expression<DateTime>? lastPlayedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (folderPath != null) 'folder_path': folderPath,
      if (executablePath != null) 'executable_path': executablePath,
      if (coverPath != null) 'cover_path': coverPath,
      if (steamAppId != null) 'steam_app_id': steamAppId,
      if (addedAt != null) 'added_at': addedAt,
      if (lastPlayedAt != null) 'last_played_at': lastPlayedAt,
    });
  }

  LocalGamesCompanion copyWith({
    Value<int>? id,
    Value<String>? title,
    Value<String>? folderPath,
    Value<String>? executablePath,
    Value<String?>? coverPath,
    Value<int?>? steamAppId,
    Value<DateTime>? addedAt,
    Value<DateTime?>? lastPlayedAt,
  }) {
    return LocalGamesCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      folderPath: folderPath ?? this.folderPath,
      executablePath: executablePath ?? this.executablePath,
      coverPath: coverPath ?? this.coverPath,
      steamAppId: steamAppId ?? this.steamAppId,
      addedAt: addedAt ?? this.addedAt,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (folderPath.present) {
      map['folder_path'] = Variable<String>(folderPath.value);
    }
    if (executablePath.present) {
      map['executable_path'] = Variable<String>(executablePath.value);
    }
    if (coverPath.present) {
      map['cover_path'] = Variable<String>(coverPath.value);
    }
    if (steamAppId.present) {
      map['steam_app_id'] = Variable<int>(steamAppId.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (lastPlayedAt.present) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalGamesCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('folderPath: $folderPath, ')
          ..write('executablePath: $executablePath, ')
          ..write('coverPath: $coverPath, ')
          ..write('steamAppId: $steamAppId, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastPlayedAt: $lastPlayedAt')
          ..write(')'))
        .toString();
  }
}

class $WorkspaceOptionsTable extends WorkspaceOptions
    with TableInfo<$WorkspaceOptionsTable, WorkspaceOption> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WorkspaceOptionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _slotMeta = const VerificationMeta('slot');
  @override
  late final GeneratedColumn<int> slot = GeneratedColumn<int>(
    'slot',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _preferencesMeta = const VerificationMeta(
    'preferences',
  );
  @override
  late final GeneratedColumn<String> preferences = GeneratedColumn<String>(
    'preferences',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [slot, preferences];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'workspace_options';
  @override
  VerificationContext validateIntegrity(
    Insertable<WorkspaceOption> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('slot')) {
      context.handle(
        _slotMeta,
        slot.isAcceptableOrUnknown(data['slot']!, _slotMeta),
      );
    }
    if (data.containsKey('preferences')) {
      context.handle(
        _preferencesMeta,
        preferences.isAcceptableOrUnknown(
          data['preferences']!,
          _preferencesMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_preferencesMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {slot};
  @override
  WorkspaceOption map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WorkspaceOption(
      slot: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}slot'],
      )!,
      preferences: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}preferences'],
      )!,
    );
  }

  @override
  $WorkspaceOptionsTable createAlias(String alias) {
    return $WorkspaceOptionsTable(attachedDatabase, alias);
  }
}

class WorkspaceOption extends DataClass implements Insertable<WorkspaceOption> {
  final int slot;
  final String preferences;
  const WorkspaceOption({required this.slot, required this.preferences});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['slot'] = Variable<int>(slot);
    map['preferences'] = Variable<String>(preferences);
    return map;
  }

  WorkspaceOptionsCompanion toCompanion(bool nullToAbsent) {
    return WorkspaceOptionsCompanion(
      slot: Value(slot),
      preferences: Value(preferences),
    );
  }

  factory WorkspaceOption.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WorkspaceOption(
      slot: serializer.fromJson<int>(json['slot']),
      preferences: serializer.fromJson<String>(json['preferences']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'slot': serializer.toJson<int>(slot),
      'preferences': serializer.toJson<String>(preferences),
    };
  }

  WorkspaceOption copyWith({int? slot, String? preferences}) => WorkspaceOption(
    slot: slot ?? this.slot,
    preferences: preferences ?? this.preferences,
  );
  WorkspaceOption copyWithCompanion(WorkspaceOptionsCompanion data) {
    return WorkspaceOption(
      slot: data.slot.present ? data.slot.value : this.slot,
      preferences: data.preferences.present
          ? data.preferences.value
          : this.preferences,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WorkspaceOption(')
          ..write('slot: $slot, ')
          ..write('preferences: $preferences')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(slot, preferences);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WorkspaceOption &&
          other.slot == this.slot &&
          other.preferences == this.preferences);
}

class WorkspaceOptionsCompanion extends UpdateCompanion<WorkspaceOption> {
  final Value<int> slot;
  final Value<String> preferences;
  const WorkspaceOptionsCompanion({
    this.slot = const Value.absent(),
    this.preferences = const Value.absent(),
  });
  WorkspaceOptionsCompanion.insert({
    this.slot = const Value.absent(),
    required String preferences,
  }) : preferences = Value(preferences);
  static Insertable<WorkspaceOption> custom({
    Expression<int>? slot,
    Expression<String>? preferences,
  }) {
    return RawValuesInsertable({
      if (slot != null) 'slot': slot,
      if (preferences != null) 'preferences': preferences,
    });
  }

  WorkspaceOptionsCompanion copyWith({
    Value<int>? slot,
    Value<String>? preferences,
  }) {
    return WorkspaceOptionsCompanion(
      slot: slot ?? this.slot,
      preferences: preferences ?? this.preferences,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (slot.present) {
      map['slot'] = Variable<int>(slot.value);
    }
    if (preferences.present) {
      map['preferences'] = Variable<String>(preferences.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WorkspaceOptionsCompanion(')
          ..write('slot: $slot, ')
          ..write('preferences: $preferences')
          ..write(')'))
        .toString();
  }
}

abstract class _$LocalWorkspaceDatabase extends GeneratedDatabase {
  _$LocalWorkspaceDatabase(QueryExecutor e) : super(e);
  $LocalWorkspaceDatabaseManager get managers =>
      $LocalWorkspaceDatabaseManager(this);
  late final $LocalGamesTable localGames = $LocalGamesTable(this);
  late final $WorkspaceOptionsTable workspaceOptions = $WorkspaceOptionsTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    localGames,
    workspaceOptions,
  ];
}

typedef $$LocalGamesTableCreateCompanionBuilder = LocalGamesCompanion Function({
  Value<int> id,
  required String title,
  required String folderPath,
  required String executablePath,
  Value<String?> coverPath,
  Value<int?> steamAppId,
  required DateTime addedAt,
  Value<DateTime?> lastPlayedAt,
});
typedef $$LocalGamesTableUpdateCompanionBuilder = LocalGamesCompanion Function({
  Value<int> id,
  Value<String> title,
  Value<String> folderPath,
  Value<String> executablePath,
  Value<String?> coverPath,
  Value<int?> steamAppId,
  Value<DateTime> addedAt,
  Value<DateTime?> lastPlayedAt,
});

class $$LocalGamesTableFilterComposer
    extends Composer<_$LocalWorkspaceDatabase, $LocalGamesTable> {
  $$LocalGamesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folderPath => $composableBuilder(
    column: $table.folderPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get executablePath => $composableBuilder(
    column: $table.executablePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coverPath => $composableBuilder(
    column: $table.coverPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get steamAppId => $composableBuilder(
    column: $table.steamAppId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalGamesTableOrderingComposer
    extends Composer<_$LocalWorkspaceDatabase, $LocalGamesTable> {
  $$LocalGamesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folderPath => $composableBuilder(
    column: $table.folderPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get executablePath => $composableBuilder(
    column: $table.executablePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coverPath => $composableBuilder(
    column: $table.coverPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get steamAppId => $composableBuilder(
    column: $table.steamAppId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalGamesTableAnnotationComposer
    extends Composer<_$LocalWorkspaceDatabase, $LocalGamesTable> {
  $$LocalGamesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get folderPath => $composableBuilder(
    column: $table.folderPath,
    builder: (column) => column,
  );

  GeneratedColumn<String> get executablePath => $composableBuilder(
    column: $table.executablePath,
    builder: (column) => column,
  );

  GeneratedColumn<String> get coverPath =>
      $composableBuilder(column: $table.coverPath, builder: (column) => column);

  GeneratedColumn<int> get steamAppId => $composableBuilder(
    column: $table.steamAppId,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => column,
  );
}

class $$LocalGamesTableTableManager
    extends
        RootTableManager<
          _$LocalWorkspaceDatabase,
          $LocalGamesTable,
          LocalGame,
          $$LocalGamesTableFilterComposer,
          $$LocalGamesTableOrderingComposer,
          $$LocalGamesTableAnnotationComposer,
          $$LocalGamesTableCreateCompanionBuilder,
          $$LocalGamesTableUpdateCompanionBuilder,
          (
            LocalGame,
            BaseReferences<
              _$LocalWorkspaceDatabase,
              $LocalGamesTable,
              LocalGame
            >,
          ),
          LocalGame,
          PrefetchHooks Function()
        > {
  $$LocalGamesTableTableManager(
    _$LocalWorkspaceDatabase db,
    $LocalGamesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalGamesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalGamesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalGamesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> folderPath = const Value.absent(),
                Value<String> executablePath = const Value.absent(),
                Value<String?> coverPath = const Value.absent(),
                Value<int?> steamAppId = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
              }) => LocalGamesCompanion(
                id: id,
                title: title,
                folderPath: folderPath,
                executablePath: executablePath,
                coverPath: coverPath,
                steamAppId: steamAppId,
                addedAt: addedAt,
                lastPlayedAt: lastPlayedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String title,
                required String folderPath,
                required String executablePath,
                Value<String?> coverPath = const Value.absent(),
                Value<int?> steamAppId = const Value.absent(),
                required DateTime addedAt,
                Value<DateTime?> lastPlayedAt = const Value.absent(),
              }) => LocalGamesCompanion.insert(
                id: id,
                title: title,
                folderPath: folderPath,
                executablePath: executablePath,
                coverPath: coverPath,
                steamAppId: steamAppId,
                addedAt: addedAt,
                lastPlayedAt: lastPlayedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LocalGamesTable, LocalGame>(table),
                  BaseReferences<
                    _$LocalWorkspaceDatabase,
                    $LocalGamesTable,
                    LocalGame
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalGamesTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalWorkspaceDatabase,
      $LocalGamesTable,
      LocalGame,
      $$LocalGamesTableFilterComposer,
      $$LocalGamesTableOrderingComposer,
      $$LocalGamesTableAnnotationComposer,
      $$LocalGamesTableCreateCompanionBuilder,
      $$LocalGamesTableUpdateCompanionBuilder,
      (
        LocalGame,
        BaseReferences<_$LocalWorkspaceDatabase, $LocalGamesTable, LocalGame>,
      ),
      LocalGame,
      PrefetchHooks Function()
    >;
typedef $$WorkspaceOptionsTableCreateCompanionBuilder =
    WorkspaceOptionsCompanion Function({
      Value<int> slot,
      required String preferences,
    });
typedef $$WorkspaceOptionsTableUpdateCompanionBuilder =
    WorkspaceOptionsCompanion Function({
      Value<int> slot,
      Value<String> preferences,
    });

class $$WorkspaceOptionsTableFilterComposer
    extends Composer<_$LocalWorkspaceDatabase, $WorkspaceOptionsTable> {
  $$WorkspaceOptionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => ColumnFilters(column),
  );
}

class $$WorkspaceOptionsTableOrderingComposer
    extends Composer<_$LocalWorkspaceDatabase, $WorkspaceOptionsTable> {
  $$WorkspaceOptionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$WorkspaceOptionsTableAnnotationComposer
    extends Composer<_$LocalWorkspaceDatabase, $WorkspaceOptionsTable> {
  $$WorkspaceOptionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get slot =>
      $composableBuilder(column: $table.slot, builder: (column) => column);

  GeneratedColumn<String> get preferences => $composableBuilder(
    column: $table.preferences,
    builder: (column) => column,
  );
}

class $$WorkspaceOptionsTableTableManager
    extends
        RootTableManager<
          _$LocalWorkspaceDatabase,
          $WorkspaceOptionsTable,
          WorkspaceOption,
          $$WorkspaceOptionsTableFilterComposer,
          $$WorkspaceOptionsTableOrderingComposer,
          $$WorkspaceOptionsTableAnnotationComposer,
          $$WorkspaceOptionsTableCreateCompanionBuilder,
          $$WorkspaceOptionsTableUpdateCompanionBuilder,
          (
            WorkspaceOption,
            BaseReferences<
              _$LocalWorkspaceDatabase,
              $WorkspaceOptionsTable,
              WorkspaceOption
            >,
          ),
          WorkspaceOption,
          PrefetchHooks Function()
        > {
  $$WorkspaceOptionsTableTableManager(
    _$LocalWorkspaceDatabase db,
    $WorkspaceOptionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WorkspaceOptionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WorkspaceOptionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WorkspaceOptionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> slot = const Value.absent(),
            Value<String> preferences = const Value.absent(),
          }) => WorkspaceOptionsCompanion(slot: slot, preferences: preferences),
          createCompanionCallback:
              ({
                Value<int> slot = const Value.absent(),
                required String preferences,
              }) => WorkspaceOptionsCompanion.insert(
                slot: slot,
                preferences: preferences,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$WorkspaceOptionsTable, WorkspaceOption>(table),
                  BaseReferences<
                    _$LocalWorkspaceDatabase,
                    $WorkspaceOptionsTable,
                    WorkspaceOption
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$WorkspaceOptionsTableProcessedTableManager =
    ProcessedTableManager<
      _$LocalWorkspaceDatabase,
      $WorkspaceOptionsTable,
      WorkspaceOption,
      $$WorkspaceOptionsTableFilterComposer,
      $$WorkspaceOptionsTableOrderingComposer,
      $$WorkspaceOptionsTableAnnotationComposer,
      $$WorkspaceOptionsTableCreateCompanionBuilder,
      $$WorkspaceOptionsTableUpdateCompanionBuilder,
      (
        WorkspaceOption,
        BaseReferences<
          _$LocalWorkspaceDatabase,
          $WorkspaceOptionsTable,
          WorkspaceOption
        >,
      ),
      WorkspaceOption,
      PrefetchHooks Function()
    >;

class $LocalWorkspaceDatabaseManager {
  final _$LocalWorkspaceDatabase _db;
  $LocalWorkspaceDatabaseManager(this._db);
  $$LocalGamesTableTableManager get localGames =>
      $$LocalGamesTableTableManager(_db, _db.localGames);
  $$WorkspaceOptionsTableTableManager get workspaceOptions =>
      $$WorkspaceOptionsTableTableManager(_db, _db.workspaceOptions);
}
