// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_repository_io.dart';

// ignore_for_file: type=lint
class $TitlesTable extends Titles with TableInfo<$TitlesTable, Title> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TitlesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _entryMeta = const VerificationMeta('entry');
  @override
  late final GeneratedColumn<int> entry = GeneratedColumn<int>(
    'entry',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderMeta = const VerificationMeta('folder');
  @override
  late final GeneratedColumn<String> folder = GeneratedColumn<String>(
    'folder',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _metadataMeta = const VerificationMeta(
    'metadata',
  );
  @override
  late final GeneratedColumn<String> metadata = GeneratedColumn<String>(
    'metadata',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [entry, name, folder, metadata];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'titles';
  @override
  VerificationContext validateIntegrity(
    Insertable<Title> instance, {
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
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    } else if (isInserting) {
      context.missing(_folderMeta);
    }
    if (data.containsKey('metadata')) {
      context.handle(
        _metadataMeta,
        metadata.isAcceptableOrUnknown(data['metadata']!, _metadataMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {entry};
  @override
  Title map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Title(
      entry: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}entry'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      metadata: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}metadata'],
      ),
    );
  }

  @override
  $TitlesTable createAlias(String alias) {
    return $TitlesTable(attachedDatabase, alias);
  }
}

class Title extends DataClass implements Insertable<Title> {
  final int entry;
  final String name;
  final String folder;
  final String? metadata;
  const Title({
    required this.entry,
    required this.name,
    required this.folder,
    this.metadata,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['entry'] = Variable<int>(entry);
    map['name'] = Variable<String>(name);
    map['folder'] = Variable<String>(folder);
    if (!nullToAbsent || metadata != null) {
      map['metadata'] = Variable<String>(metadata);
    }
    return map;
  }

  TitlesCompanion toCompanion(bool nullToAbsent) {
    return TitlesCompanion(
      entry: Value(entry),
      name: Value(name),
      folder: Value(folder),
      metadata: metadata == null && nullToAbsent
          ? const Value.absent()
          : Value(metadata),
    );
  }

  factory Title.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Title(
      entry: serializer.fromJson<int>(json['entry']),
      name: serializer.fromJson<String>(json['name']),
      folder: serializer.fromJson<String>(json['folder']),
      metadata: serializer.fromJson<String?>(json['metadata']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'entry': serializer.toJson<int>(entry),
      'name': serializer.toJson<String>(name),
      'folder': serializer.toJson<String>(folder),
      'metadata': serializer.toJson<String?>(metadata),
    };
  }

  Title copyWith({
    int? entry,
    String? name,
    String? folder,
    Value<String?> metadata = const Value.absent(),
  }) => Title(
    entry: entry ?? this.entry,
    name: name ?? this.name,
    folder: folder ?? this.folder,
    metadata: metadata.present ? metadata.value : this.metadata,
  );
  Title copyWithCompanion(TitlesCompanion data) {
    return Title(
      entry: data.entry.present ? data.entry.value : this.entry,
      name: data.name.present ? data.name.value : this.name,
      folder: data.folder.present ? data.folder.value : this.folder,
      metadata: data.metadata.present ? data.metadata.value : this.metadata,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Title(')
          ..write('entry: $entry, ')
          ..write('name: $name, ')
          ..write('folder: $folder, ')
          ..write('metadata: $metadata')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(entry, name, folder, metadata);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Title &&
          other.entry == this.entry &&
          other.name == this.name &&
          other.folder == this.folder &&
          other.metadata == this.metadata);
}

class TitlesCompanion extends UpdateCompanion<Title> {
  final Value<int> entry;
  final Value<String> name;
  final Value<String> folder;
  final Value<String?> metadata;
  const TitlesCompanion({
    this.entry = const Value.absent(),
    this.name = const Value.absent(),
    this.folder = const Value.absent(),
    this.metadata = const Value.absent(),
  });
  TitlesCompanion.insert({
    this.entry = const Value.absent(),
    required String name,
    required String folder,
    this.metadata = const Value.absent(),
  }) : name = Value(name),
       folder = Value(folder);
  static Insertable<Title> custom({
    Expression<int>? entry,
    Expression<String>? name,
    Expression<String>? folder,
    Expression<String>? metadata,
  }) {
    return RawValuesInsertable({
      if (entry != null) 'entry': entry,
      if (name != null) 'name': name,
      if (folder != null) 'folder': folder,
      if (metadata != null) 'metadata': metadata,
    });
  }

  TitlesCompanion copyWith({
    Value<int>? entry,
    Value<String>? name,
    Value<String>? folder,
    Value<String?>? metadata,
  }) {
    return TitlesCompanion(
      entry: entry ?? this.entry,
      name: name ?? this.name,
      folder: folder ?? this.folder,
      metadata: metadata ?? this.metadata,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (entry.present) {
      map['entry'] = Variable<int>(entry.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (metadata.present) {
      map['metadata'] = Variable<String>(metadata.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TitlesCompanion(')
          ..write('entry: $entry, ')
          ..write('name: $name, ')
          ..write('folder: $folder, ')
          ..write('metadata: $metadata')
          ..write(')'))
        .toString();
  }
}

class $ProfileOptionsTable extends ProfileOptions
    with TableInfo<$ProfileOptionsTable, ProfileOption> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProfileOptionsTable(this.attachedDatabase, [this._alias]);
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
  static const String $name = 'profile_options';
  @override
  VerificationContext validateIntegrity(
    Insertable<ProfileOption> instance, {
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
  ProfileOption map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProfileOption(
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
  $ProfileOptionsTable createAlias(String alias) {
    return $ProfileOptionsTable(attachedDatabase, alias);
  }
}

class ProfileOption extends DataClass implements Insertable<ProfileOption> {
  final int slot;
  final String preferences;
  const ProfileOption({required this.slot, required this.preferences});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['slot'] = Variable<int>(slot);
    map['preferences'] = Variable<String>(preferences);
    return map;
  }

  ProfileOptionsCompanion toCompanion(bool nullToAbsent) {
    return ProfileOptionsCompanion(
      slot: Value(slot),
      preferences: Value(preferences),
    );
  }

  factory ProfileOption.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProfileOption(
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

  ProfileOption copyWith({int? slot, String? preferences}) => ProfileOption(
    slot: slot ?? this.slot,
    preferences: preferences ?? this.preferences,
  );
  ProfileOption copyWithCompanion(ProfileOptionsCompanion data) {
    return ProfileOption(
      slot: data.slot.present ? data.slot.value : this.slot,
      preferences: data.preferences.present
          ? data.preferences.value
          : this.preferences,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProfileOption(')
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
      (other is ProfileOption &&
          other.slot == this.slot &&
          other.preferences == this.preferences);
}

class ProfileOptionsCompanion extends UpdateCompanion<ProfileOption> {
  final Value<int> slot;
  final Value<String> preferences;
  const ProfileOptionsCompanion({
    this.slot = const Value.absent(),
    this.preferences = const Value.absent(),
  });
  ProfileOptionsCompanion.insert({
    this.slot = const Value.absent(),
    required String preferences,
  }) : preferences = Value(preferences);
  static Insertable<ProfileOption> custom({
    Expression<int>? slot,
    Expression<String>? preferences,
  }) {
    return RawValuesInsertable({
      if (slot != null) 'slot': slot,
      if (preferences != null) 'preferences': preferences,
    });
  }

  ProfileOptionsCompanion copyWith({
    Value<int>? slot,
    Value<String>? preferences,
  }) {
    return ProfileOptionsCompanion(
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
    return (StringBuffer('ProfileOptionsCompanion(')
          ..write('slot: $slot, ')
          ..write('preferences: $preferences')
          ..write(')'))
        .toString();
  }
}

class $SaveMappingsTable extends SaveMappings
    with TableInfo<$SaveMappingsTable, SaveMapping> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SaveMappingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _entryMeta = const VerificationMeta('entry');
  @override
  late final GeneratedColumn<int> entry = GeneratedColumn<int>(
    'entry',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _folderMeta = const VerificationMeta('folder');
  @override
  late final GeneratedColumn<String> folder = GeneratedColumn<String>(
    'folder',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _manifestPathMeta = const VerificationMeta(
    'manifestPath',
  );
  @override
  late final GeneratedColumn<String> manifestPath = GeneratedColumn<String>(
    'manifest_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _manifestTitleMeta = const VerificationMeta(
    'manifestTitle',
  );
  @override
  late final GeneratedColumn<String> manifestTitle = GeneratedColumn<String>(
    'manifest_title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _manifestDigestMeta = const VerificationMeta(
    'manifestDigest',
  );
  @override
  late final GeneratedColumn<String> manifestDigest = GeneratedColumn<String>(
    'manifest_digest',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _extraDirectoriesMeta = const VerificationMeta(
    'extraDirectories',
  );
  @override
  late final GeneratedColumn<String> extraDirectories = GeneratedColumn<String>(
    'extra_directories',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _registryValuesMeta = const VerificationMeta(
    'registryValues',
  );
  @override
  late final GeneratedColumn<String> registryValues = GeneratedColumn<String>(
    'registry_values',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    entry,
    folder,
    manifestPath,
    manifestTitle,
    manifestDigest,
    extraDirectories,
    registryValues,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'save_mappings';
  @override
  VerificationContext validateIntegrity(
    Insertable<SaveMapping> instance, {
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
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    } else if (isInserting) {
      context.missing(_folderMeta);
    }
    if (data.containsKey('manifest_path')) {
      context.handle(
        _manifestPathMeta,
        manifestPath.isAcceptableOrUnknown(
          data['manifest_path']!,
          _manifestPathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_manifestPathMeta);
    }
    if (data.containsKey('manifest_title')) {
      context.handle(
        _manifestTitleMeta,
        manifestTitle.isAcceptableOrUnknown(
          data['manifest_title']!,
          _manifestTitleMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_manifestTitleMeta);
    }
    if (data.containsKey('manifest_digest')) {
      context.handle(
        _manifestDigestMeta,
        manifestDigest.isAcceptableOrUnknown(
          data['manifest_digest']!,
          _manifestDigestMeta,
        ),
      );
    }
    if (data.containsKey('extra_directories')) {
      context.handle(
        _extraDirectoriesMeta,
        extraDirectories.isAcceptableOrUnknown(
          data['extra_directories']!,
          _extraDirectoriesMeta,
        ),
      );
    }
    if (data.containsKey('registry_values')) {
      context.handle(
        _registryValuesMeta,
        registryValues.isAcceptableOrUnknown(
          data['registry_values']!,
          _registryValuesMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {entry};
  @override
  SaveMapping map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SaveMapping(
      entry: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}entry'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      manifestPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest_path'],
      )!,
      manifestTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest_title'],
      )!,
      manifestDigest: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest_digest'],
      )!,
      extraDirectories: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}extra_directories'],
      )!,
      registryValues: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}registry_values'],
      )!,
    );
  }

  @override
  $SaveMappingsTable createAlias(String alias) {
    return $SaveMappingsTable(attachedDatabase, alias);
  }
}

class SaveMapping extends DataClass implements Insertable<SaveMapping> {
  final int entry;
  final String folder;
  final String manifestPath;
  final String manifestTitle;
  final String manifestDigest;
  final String extraDirectories;
  final String registryValues;
  const SaveMapping({
    required this.entry,
    required this.folder,
    required this.manifestPath,
    required this.manifestTitle,
    required this.manifestDigest,
    required this.extraDirectories,
    required this.registryValues,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['entry'] = Variable<int>(entry);
    map['folder'] = Variable<String>(folder);
    map['manifest_path'] = Variable<String>(manifestPath);
    map['manifest_title'] = Variable<String>(manifestTitle);
    map['manifest_digest'] = Variable<String>(manifestDigest);
    map['extra_directories'] = Variable<String>(extraDirectories);
    map['registry_values'] = Variable<String>(registryValues);
    return map;
  }

  SaveMappingsCompanion toCompanion(bool nullToAbsent) {
    return SaveMappingsCompanion(
      entry: Value(entry),
      folder: Value(folder),
      manifestPath: Value(manifestPath),
      manifestTitle: Value(manifestTitle),
      manifestDigest: Value(manifestDigest),
      extraDirectories: Value(extraDirectories),
      registryValues: Value(registryValues),
    );
  }

  factory SaveMapping.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SaveMapping(
      entry: serializer.fromJson<int>(json['entry']),
      folder: serializer.fromJson<String>(json['folder']),
      manifestPath: serializer.fromJson<String>(json['manifestPath']),
      manifestTitle: serializer.fromJson<String>(json['manifestTitle']),
      manifestDigest: serializer.fromJson<String>(json['manifestDigest']),
      extraDirectories: serializer.fromJson<String>(json['extraDirectories']),
      registryValues: serializer.fromJson<String>(json['registryValues']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'entry': serializer.toJson<int>(entry),
      'folder': serializer.toJson<String>(folder),
      'manifestPath': serializer.toJson<String>(manifestPath),
      'manifestTitle': serializer.toJson<String>(manifestTitle),
      'manifestDigest': serializer.toJson<String>(manifestDigest),
      'extraDirectories': serializer.toJson<String>(extraDirectories),
      'registryValues': serializer.toJson<String>(registryValues),
    };
  }

  SaveMapping copyWith({
    int? entry,
    String? folder,
    String? manifestPath,
    String? manifestTitle,
    String? manifestDigest,
    String? extraDirectories,
    String? registryValues,
  }) => SaveMapping(
    entry: entry ?? this.entry,
    folder: folder ?? this.folder,
    manifestPath: manifestPath ?? this.manifestPath,
    manifestTitle: manifestTitle ?? this.manifestTitle,
    manifestDigest: manifestDigest ?? this.manifestDigest,
    extraDirectories: extraDirectories ?? this.extraDirectories,
    registryValues: registryValues ?? this.registryValues,
  );
  SaveMapping copyWithCompanion(SaveMappingsCompanion data) {
    return SaveMapping(
      entry: data.entry.present ? data.entry.value : this.entry,
      folder: data.folder.present ? data.folder.value : this.folder,
      manifestPath: data.manifestPath.present
          ? data.manifestPath.value
          : this.manifestPath,
      manifestTitle: data.manifestTitle.present
          ? data.manifestTitle.value
          : this.manifestTitle,
      manifestDigest: data.manifestDigest.present
          ? data.manifestDigest.value
          : this.manifestDigest,
      extraDirectories: data.extraDirectories.present
          ? data.extraDirectories.value
          : this.extraDirectories,
      registryValues: data.registryValues.present
          ? data.registryValues.value
          : this.registryValues,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SaveMapping(')
          ..write('entry: $entry, ')
          ..write('folder: $folder, ')
          ..write('manifestPath: $manifestPath, ')
          ..write('manifestTitle: $manifestTitle, ')
          ..write('manifestDigest: $manifestDigest, ')
          ..write('extraDirectories: $extraDirectories, ')
          ..write('registryValues: $registryValues')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    entry,
    folder,
    manifestPath,
    manifestTitle,
    manifestDigest,
    extraDirectories,
    registryValues,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SaveMapping &&
          other.entry == this.entry &&
          other.folder == this.folder &&
          other.manifestPath == this.manifestPath &&
          other.manifestTitle == this.manifestTitle &&
          other.manifestDigest == this.manifestDigest &&
          other.extraDirectories == this.extraDirectories &&
          other.registryValues == this.registryValues);
}

class SaveMappingsCompanion extends UpdateCompanion<SaveMapping> {
  final Value<int> entry;
  final Value<String> folder;
  final Value<String> manifestPath;
  final Value<String> manifestTitle;
  final Value<String> manifestDigest;
  final Value<String> extraDirectories;
  final Value<String> registryValues;
  const SaveMappingsCompanion({
    this.entry = const Value.absent(),
    this.folder = const Value.absent(),
    this.manifestPath = const Value.absent(),
    this.manifestTitle = const Value.absent(),
    this.manifestDigest = const Value.absent(),
    this.extraDirectories = const Value.absent(),
    this.registryValues = const Value.absent(),
  });
  SaveMappingsCompanion.insert({
    this.entry = const Value.absent(),
    required String folder,
    required String manifestPath,
    required String manifestTitle,
    this.manifestDigest = const Value.absent(),
    this.extraDirectories = const Value.absent(),
    this.registryValues = const Value.absent(),
  }) : folder = Value(folder),
       manifestPath = Value(manifestPath),
       manifestTitle = Value(manifestTitle);
  static Insertable<SaveMapping> custom({
    Expression<int>? entry,
    Expression<String>? folder,
    Expression<String>? manifestPath,
    Expression<String>? manifestTitle,
    Expression<String>? manifestDigest,
    Expression<String>? extraDirectories,
    Expression<String>? registryValues,
  }) {
    return RawValuesInsertable({
      if (entry != null) 'entry': entry,
      if (folder != null) 'folder': folder,
      if (manifestPath != null) 'manifest_path': manifestPath,
      if (manifestTitle != null) 'manifest_title': manifestTitle,
      if (manifestDigest != null) 'manifest_digest': manifestDigest,
      if (extraDirectories != null) 'extra_directories': extraDirectories,
      if (registryValues != null) 'registry_values': registryValues,
    });
  }

  SaveMappingsCompanion copyWith({
    Value<int>? entry,
    Value<String>? folder,
    Value<String>? manifestPath,
    Value<String>? manifestTitle,
    Value<String>? manifestDigest,
    Value<String>? extraDirectories,
    Value<String>? registryValues,
  }) {
    return SaveMappingsCompanion(
      entry: entry ?? this.entry,
      folder: folder ?? this.folder,
      manifestPath: manifestPath ?? this.manifestPath,
      manifestTitle: manifestTitle ?? this.manifestTitle,
      manifestDigest: manifestDigest ?? this.manifestDigest,
      extraDirectories: extraDirectories ?? this.extraDirectories,
      registryValues: registryValues ?? this.registryValues,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (entry.present) {
      map['entry'] = Variable<int>(entry.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (manifestPath.present) {
      map['manifest_path'] = Variable<String>(manifestPath.value);
    }
    if (manifestTitle.present) {
      map['manifest_title'] = Variable<String>(manifestTitle.value);
    }
    if (manifestDigest.present) {
      map['manifest_digest'] = Variable<String>(manifestDigest.value);
    }
    if (extraDirectories.present) {
      map['extra_directories'] = Variable<String>(extraDirectories.value);
    }
    if (registryValues.present) {
      map['registry_values'] = Variable<String>(registryValues.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SaveMappingsCompanion(')
          ..write('entry: $entry, ')
          ..write('folder: $folder, ')
          ..write('manifestPath: $manifestPath, ')
          ..write('manifestTitle: $manifestTitle, ')
          ..write('manifestDigest: $manifestDigest, ')
          ..write('extraDirectories: $extraDirectories, ')
          ..write('registryValues: $registryValues')
          ..write(')'))
        .toString();
  }
}

abstract class _$LibraryDatabase extends GeneratedDatabase {
  _$LibraryDatabase(QueryExecutor e) : super(e);
  $LibraryDatabaseManager get managers => $LibraryDatabaseManager(this);
  late final $TitlesTable titles = $TitlesTable(this);
  late final $ProfileOptionsTable profileOptions = $ProfileOptionsTable(this);
  late final $SaveMappingsTable saveMappings = $SaveMappingsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    titles,
    profileOptions,
    saveMappings,
  ];
}

typedef $$TitlesTableCreateCompanionBuilder = TitlesCompanion Function({
  Value<int> entry,
  required String name,
  required String folder,
  Value<String?> metadata,
});
typedef $$TitlesTableUpdateCompanionBuilder = TitlesCompanion Function({
  Value<int> entry,
  Value<String> name,
  Value<String> folder,
  Value<String?> metadata,
});

class $$TitlesTableFilterComposer
    extends Composer<_$LibraryDatabase, $TitlesTable> {
  $$TitlesTableFilterComposer({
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

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get metadata => $composableBuilder(
    column: $table.metadata,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TitlesTableOrderingComposer
    extends Composer<_$LibraryDatabase, $TitlesTable> {
  $$TitlesTableOrderingComposer({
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

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get metadata => $composableBuilder(
    column: $table.metadata,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TitlesTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $TitlesTable> {
  $$TitlesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get entry =>
      $composableBuilder(column: $table.entry, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<String> get metadata =>
      $composableBuilder(column: $table.metadata, builder: (column) => column);
}

class $$TitlesTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $TitlesTable,
          Title,
          $$TitlesTableFilterComposer,
          $$TitlesTableOrderingComposer,
          $$TitlesTableAnnotationComposer,
          $$TitlesTableCreateCompanionBuilder,
          $$TitlesTableUpdateCompanionBuilder,
          (Title, BaseReferences<_$LibraryDatabase, $TitlesTable, Title>),
          Title,
          PrefetchHooks Function()
        > {
  $$TitlesTableTableManager(_$LibraryDatabase db, $TitlesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TitlesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TitlesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TitlesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<String?> metadata = const Value.absent(),
              }) => TitlesCompanion(
                entry: entry,
                name: name,
                folder: folder,
                metadata: metadata,
              ),
          createCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                required String name,
                required String folder,
                Value<String?> metadata = const Value.absent(),
              }) => TitlesCompanion.insert(
                entry: entry,
                name: name,
                folder: folder,
                metadata: metadata,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TitlesTable, Title>(table),
                  BaseReferences<_$LibraryDatabase, $TitlesTable, Title>(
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

typedef $$TitlesTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $TitlesTable,
      Title,
      $$TitlesTableFilterComposer,
      $$TitlesTableOrderingComposer,
      $$TitlesTableAnnotationComposer,
      $$TitlesTableCreateCompanionBuilder,
      $$TitlesTableUpdateCompanionBuilder,
      (Title, BaseReferences<_$LibraryDatabase, $TitlesTable, Title>),
      Title,
      PrefetchHooks Function()
    >;
typedef $$ProfileOptionsTableCreateCompanionBuilder =
    ProfileOptionsCompanion Function({
      Value<int> slot,
      required String preferences,
    });
typedef $$ProfileOptionsTableUpdateCompanionBuilder =
    ProfileOptionsCompanion Function({
      Value<int> slot,
      Value<String> preferences,
    });

class $$ProfileOptionsTableFilterComposer
    extends Composer<_$LibraryDatabase, $ProfileOptionsTable> {
  $$ProfileOptionsTableFilterComposer({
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

class $$ProfileOptionsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $ProfileOptionsTable> {
  $$ProfileOptionsTableOrderingComposer({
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

class $$ProfileOptionsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $ProfileOptionsTable> {
  $$ProfileOptionsTableAnnotationComposer({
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

class $$ProfileOptionsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $ProfileOptionsTable,
          ProfileOption,
          $$ProfileOptionsTableFilterComposer,
          $$ProfileOptionsTableOrderingComposer,
          $$ProfileOptionsTableAnnotationComposer,
          $$ProfileOptionsTableCreateCompanionBuilder,
          $$ProfileOptionsTableUpdateCompanionBuilder,
          (
            ProfileOption,
            BaseReferences<
              _$LibraryDatabase,
              $ProfileOptionsTable,
              ProfileOption
            >,
          ),
          ProfileOption,
          PrefetchHooks Function()
        > {
  $$ProfileOptionsTableTableManager(
    _$LibraryDatabase db,
    $ProfileOptionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ProfileOptionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ProfileOptionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ProfileOptionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> slot = const Value.absent(),
            Value<String> preferences = const Value.absent(),
          }) => ProfileOptionsCompanion(slot: slot, preferences: preferences),
          createCompanionCallback:
              ({
                Value<int> slot = const Value.absent(),
                required String preferences,
              }) => ProfileOptionsCompanion.insert(
                slot: slot,
                preferences: preferences,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ProfileOptionsTable, ProfileOption>(table),
                  BaseReferences<
                    _$LibraryDatabase,
                    $ProfileOptionsTable,
                    ProfileOption
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ProfileOptionsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $ProfileOptionsTable,
      ProfileOption,
      $$ProfileOptionsTableFilterComposer,
      $$ProfileOptionsTableOrderingComposer,
      $$ProfileOptionsTableAnnotationComposer,
      $$ProfileOptionsTableCreateCompanionBuilder,
      $$ProfileOptionsTableUpdateCompanionBuilder,
      (
        ProfileOption,
        BaseReferences<_$LibraryDatabase, $ProfileOptionsTable, ProfileOption>,
      ),
      ProfileOption,
      PrefetchHooks Function()
    >;
typedef $$SaveMappingsTableCreateCompanionBuilder =
    SaveMappingsCompanion Function({
      Value<int> entry,
      required String folder,
      required String manifestPath,
      required String manifestTitle,
      Value<String> manifestDigest,
      Value<String> extraDirectories,
      Value<String> registryValues,
    });
typedef $$SaveMappingsTableUpdateCompanionBuilder =
    SaveMappingsCompanion Function({
      Value<int> entry,
      Value<String> folder,
      Value<String> manifestPath,
      Value<String> manifestTitle,
      Value<String> manifestDigest,
      Value<String> extraDirectories,
      Value<String> registryValues,
    });

class $$SaveMappingsTableFilterComposer
    extends Composer<_$LibraryDatabase, $SaveMappingsTable> {
  $$SaveMappingsTableFilterComposer({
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

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifestPath => $composableBuilder(
    column: $table.manifestPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifestTitle => $composableBuilder(
    column: $table.manifestTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifestDigest => $composableBuilder(
    column: $table.manifestDigest,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get extraDirectories => $composableBuilder(
    column: $table.extraDirectories,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get registryValues => $composableBuilder(
    column: $table.registryValues,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SaveMappingsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $SaveMappingsTable> {
  $$SaveMappingsTableOrderingComposer({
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

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifestPath => $composableBuilder(
    column: $table.manifestPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifestTitle => $composableBuilder(
    column: $table.manifestTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifestDigest => $composableBuilder(
    column: $table.manifestDigest,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get extraDirectories => $composableBuilder(
    column: $table.extraDirectories,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get registryValues => $composableBuilder(
    column: $table.registryValues,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SaveMappingsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $SaveMappingsTable> {
  $$SaveMappingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get entry =>
      $composableBuilder(column: $table.entry, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<String> get manifestPath => $composableBuilder(
    column: $table.manifestPath,
    builder: (column) => column,
  );

  GeneratedColumn<String> get manifestTitle => $composableBuilder(
    column: $table.manifestTitle,
    builder: (column) => column,
  );

  GeneratedColumn<String> get manifestDigest => $composableBuilder(
    column: $table.manifestDigest,
    builder: (column) => column,
  );

  GeneratedColumn<String> get extraDirectories => $composableBuilder(
    column: $table.extraDirectories,
    builder: (column) => column,
  );

  GeneratedColumn<String> get registryValues => $composableBuilder(
    column: $table.registryValues,
    builder: (column) => column,
  );
}

class $$SaveMappingsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $SaveMappingsTable,
          SaveMapping,
          $$SaveMappingsTableFilterComposer,
          $$SaveMappingsTableOrderingComposer,
          $$SaveMappingsTableAnnotationComposer,
          $$SaveMappingsTableCreateCompanionBuilder,
          $$SaveMappingsTableUpdateCompanionBuilder,
          (
            SaveMapping,
            BaseReferences<_$LibraryDatabase, $SaveMappingsTable, SaveMapping>,
          ),
          SaveMapping,
          PrefetchHooks Function()
        > {
  $$SaveMappingsTableTableManager(
    _$LibraryDatabase db,
    $SaveMappingsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SaveMappingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SaveMappingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SaveMappingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<String> manifestPath = const Value.absent(),
                Value<String> manifestTitle = const Value.absent(),
                Value<String> manifestDigest = const Value.absent(),
                Value<String> extraDirectories = const Value.absent(),
                Value<String> registryValues = const Value.absent(),
              }) => SaveMappingsCompanion(
                entry: entry,
                folder: folder,
                manifestPath: manifestPath,
                manifestTitle: manifestTitle,
                manifestDigest: manifestDigest,
                extraDirectories: extraDirectories,
                registryValues: registryValues,
              ),
          createCompanionCallback:
              ({
                Value<int> entry = const Value.absent(),
                required String folder,
                required String manifestPath,
                required String manifestTitle,
                Value<String> manifestDigest = const Value.absent(),
                Value<String> extraDirectories = const Value.absent(),
                Value<String> registryValues = const Value.absent(),
              }) => SaveMappingsCompanion.insert(
                entry: entry,
                folder: folder,
                manifestPath: manifestPath,
                manifestTitle: manifestTitle,
                manifestDigest: manifestDigest,
                extraDirectories: extraDirectories,
                registryValues: registryValues,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SaveMappingsTable, SaveMapping>(table),
                  BaseReferences<
                    _$LibraryDatabase,
                    $SaveMappingsTable,
                    SaveMapping
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SaveMappingsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $SaveMappingsTable,
      SaveMapping,
      $$SaveMappingsTableFilterComposer,
      $$SaveMappingsTableOrderingComposer,
      $$SaveMappingsTableAnnotationComposer,
      $$SaveMappingsTableCreateCompanionBuilder,
      $$SaveMappingsTableUpdateCompanionBuilder,
      (
        SaveMapping,
        BaseReferences<_$LibraryDatabase, $SaveMappingsTable, SaveMapping>,
      ),
      SaveMapping,
      PrefetchHooks Function()
    >;

class $LibraryDatabaseManager {
  final _$LibraryDatabase _db;
  $LibraryDatabaseManager(this._db);
  $$TitlesTableTableManager get titles =>
      $$TitlesTableTableManager(_db, _db.titles);
  $$ProfileOptionsTableTableManager get profileOptions =>
      $$ProfileOptionsTableTableManager(_db, _db.profileOptions);
  $$SaveMappingsTableTableManager get saveMappings =>
      $$SaveMappingsTableTableManager(_db, _db.saveMappings);
}

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(libraryDatabase)
final libraryDatabaseProvider = LibraryDatabaseProvider._();

final class LibraryDatabaseProvider
    extends
        $FunctionalProvider<LibraryDatabase, LibraryDatabase, LibraryDatabase>
    with $Provider<LibraryDatabase> {
  LibraryDatabaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'libraryDatabaseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$libraryDatabaseHash();

  @$internal
  @override
  $ProviderElement<LibraryDatabase> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  LibraryDatabase create(Ref ref) {
    return libraryDatabase(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LibraryDatabase value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LibraryDatabase>(value),
    );
  }
}

String _$libraryDatabaseHash() => r'52261d22a75c94580707615923aa69dd327d86df';
