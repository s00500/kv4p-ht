// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $ChannelMemoriesTable extends ChannelMemories
    with TableInfo<$ChannelMemoriesTable, ChannelMemory> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChannelMemoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _memoryIdMeta = const VerificationMeta(
    'memoryId',
  );
  @override
  late final GeneratedColumn<int> memoryId = GeneratedColumn<int>(
    'memory_id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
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
  static const VerificationMeta _frequencyMeta = const VerificationMeta(
    'frequency',
  );
  @override
  late final GeneratedColumn<String> frequency = GeneratedColumn<String>(
    'frequency',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _offsetMeta = const VerificationMeta('offset');
  @override
  late final GeneratedColumn<int> offset = GeneratedColumn<int>(
    'offset',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _txToneMeta = const VerificationMeta('txTone');
  @override
  late final GeneratedColumn<String> txTone = GeneratedColumn<String>(
    'tx_tone',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('None'),
  );
  static const VerificationMeta _rxToneMeta = const VerificationMeta('rxTone');
  @override
  late final GeneratedColumn<String> rxTone = GeneratedColumn<String>(
    'rx_tone',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('None'),
  );
  static const VerificationMeta _memoryGroupMeta = const VerificationMeta(
    'memoryGroup',
  );
  @override
  late final GeneratedColumn<String> memoryGroup = GeneratedColumn<String>(
    'memory_group',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _offsetKhzMeta = const VerificationMeta(
    'offsetKhz',
  );
  @override
  late final GeneratedColumn<int> offsetKhz = GeneratedColumn<int>(
    'offset_khz',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(600),
  );
  static const VerificationMeta _skipDuringScanMeta = const VerificationMeta(
    'skipDuringScan',
  );
  @override
  late final GeneratedColumn<bool> skipDuringScan = GeneratedColumn<bool>(
    'skip_during_scan',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("skip_during_scan" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    memoryId,
    name,
    frequency,
    offset,
    txTone,
    rxTone,
    memoryGroup,
    offsetKhz,
    skipDuringScan,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'channel_memories';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChannelMemory> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('memory_id')) {
      context.handle(
        _memoryIdMeta,
        memoryId.isAcceptableOrUnknown(data['memory_id']!, _memoryIdMeta),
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
    if (data.containsKey('frequency')) {
      context.handle(
        _frequencyMeta,
        frequency.isAcceptableOrUnknown(data['frequency']!, _frequencyMeta),
      );
    } else if (isInserting) {
      context.missing(_frequencyMeta);
    }
    if (data.containsKey('offset')) {
      context.handle(
        _offsetMeta,
        offset.isAcceptableOrUnknown(data['offset']!, _offsetMeta),
      );
    }
    if (data.containsKey('tx_tone')) {
      context.handle(
        _txToneMeta,
        txTone.isAcceptableOrUnknown(data['tx_tone']!, _txToneMeta),
      );
    }
    if (data.containsKey('rx_tone')) {
      context.handle(
        _rxToneMeta,
        rxTone.isAcceptableOrUnknown(data['rx_tone']!, _rxToneMeta),
      );
    }
    if (data.containsKey('memory_group')) {
      context.handle(
        _memoryGroupMeta,
        memoryGroup.isAcceptableOrUnknown(
          data['memory_group']!,
          _memoryGroupMeta,
        ),
      );
    }
    if (data.containsKey('offset_khz')) {
      context.handle(
        _offsetKhzMeta,
        offsetKhz.isAcceptableOrUnknown(data['offset_khz']!, _offsetKhzMeta),
      );
    }
    if (data.containsKey('skip_during_scan')) {
      context.handle(
        _skipDuringScanMeta,
        skipDuringScan.isAcceptableOrUnknown(
          data['skip_during_scan']!,
          _skipDuringScanMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {memoryId};
  @override
  ChannelMemory map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChannelMemory(
      memoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}memory_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      frequency: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}frequency'],
      )!,
      offset: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}offset'],
      )!,
      txTone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tx_tone'],
      )!,
      rxTone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rx_tone'],
      )!,
      memoryGroup: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}memory_group'],
      ),
      offsetKhz: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}offset_khz'],
      )!,
      skipDuringScan: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}skip_during_scan'],
      )!,
    );
  }

  @override
  $ChannelMemoriesTable createAlias(String alias) {
    return $ChannelMemoriesTable(attachedDatabase, alias);
  }
}

class ChannelMemory extends DataClass implements Insertable<ChannelMemory> {
  final int memoryId;
  final String name;
  final String frequency;
  final int offset;
  final String txTone;
  final String rxTone;
  final String? memoryGroup;
  final int offsetKhz;
  final bool skipDuringScan;
  const ChannelMemory({
    required this.memoryId,
    required this.name,
    required this.frequency,
    required this.offset,
    required this.txTone,
    required this.rxTone,
    this.memoryGroup,
    required this.offsetKhz,
    required this.skipDuringScan,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['memory_id'] = Variable<int>(memoryId);
    map['name'] = Variable<String>(name);
    map['frequency'] = Variable<String>(frequency);
    map['offset'] = Variable<int>(offset);
    map['tx_tone'] = Variable<String>(txTone);
    map['rx_tone'] = Variable<String>(rxTone);
    if (!nullToAbsent || memoryGroup != null) {
      map['memory_group'] = Variable<String>(memoryGroup);
    }
    map['offset_khz'] = Variable<int>(offsetKhz);
    map['skip_during_scan'] = Variable<bool>(skipDuringScan);
    return map;
  }

  ChannelMemoriesCompanion toCompanion(bool nullToAbsent) {
    return ChannelMemoriesCompanion(
      memoryId: Value(memoryId),
      name: Value(name),
      frequency: Value(frequency),
      offset: Value(offset),
      txTone: Value(txTone),
      rxTone: Value(rxTone),
      memoryGroup: memoryGroup == null && nullToAbsent
          ? const Value.absent()
          : Value(memoryGroup),
      offsetKhz: Value(offsetKhz),
      skipDuringScan: Value(skipDuringScan),
    );
  }

  factory ChannelMemory.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChannelMemory(
      memoryId: serializer.fromJson<int>(json['memoryId']),
      name: serializer.fromJson<String>(json['name']),
      frequency: serializer.fromJson<String>(json['frequency']),
      offset: serializer.fromJson<int>(json['offset']),
      txTone: serializer.fromJson<String>(json['txTone']),
      rxTone: serializer.fromJson<String>(json['rxTone']),
      memoryGroup: serializer.fromJson<String?>(json['memoryGroup']),
      offsetKhz: serializer.fromJson<int>(json['offsetKhz']),
      skipDuringScan: serializer.fromJson<bool>(json['skipDuringScan']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'memoryId': serializer.toJson<int>(memoryId),
      'name': serializer.toJson<String>(name),
      'frequency': serializer.toJson<String>(frequency),
      'offset': serializer.toJson<int>(offset),
      'txTone': serializer.toJson<String>(txTone),
      'rxTone': serializer.toJson<String>(rxTone),
      'memoryGroup': serializer.toJson<String?>(memoryGroup),
      'offsetKhz': serializer.toJson<int>(offsetKhz),
      'skipDuringScan': serializer.toJson<bool>(skipDuringScan),
    };
  }

  ChannelMemory copyWith({
    int? memoryId,
    String? name,
    String? frequency,
    int? offset,
    String? txTone,
    String? rxTone,
    Value<String?> memoryGroup = const Value.absent(),
    int? offsetKhz,
    bool? skipDuringScan,
  }) => ChannelMemory(
    memoryId: memoryId ?? this.memoryId,
    name: name ?? this.name,
    frequency: frequency ?? this.frequency,
    offset: offset ?? this.offset,
    txTone: txTone ?? this.txTone,
    rxTone: rxTone ?? this.rxTone,
    memoryGroup: memoryGroup.present ? memoryGroup.value : this.memoryGroup,
    offsetKhz: offsetKhz ?? this.offsetKhz,
    skipDuringScan: skipDuringScan ?? this.skipDuringScan,
  );
  ChannelMemory copyWithCompanion(ChannelMemoriesCompanion data) {
    return ChannelMemory(
      memoryId: data.memoryId.present ? data.memoryId.value : this.memoryId,
      name: data.name.present ? data.name.value : this.name,
      frequency: data.frequency.present ? data.frequency.value : this.frequency,
      offset: data.offset.present ? data.offset.value : this.offset,
      txTone: data.txTone.present ? data.txTone.value : this.txTone,
      rxTone: data.rxTone.present ? data.rxTone.value : this.rxTone,
      memoryGroup: data.memoryGroup.present
          ? data.memoryGroup.value
          : this.memoryGroup,
      offsetKhz: data.offsetKhz.present ? data.offsetKhz.value : this.offsetKhz,
      skipDuringScan: data.skipDuringScan.present
          ? data.skipDuringScan.value
          : this.skipDuringScan,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChannelMemory(')
          ..write('memoryId: $memoryId, ')
          ..write('name: $name, ')
          ..write('frequency: $frequency, ')
          ..write('offset: $offset, ')
          ..write('txTone: $txTone, ')
          ..write('rxTone: $rxTone, ')
          ..write('memoryGroup: $memoryGroup, ')
          ..write('offsetKhz: $offsetKhz, ')
          ..write('skipDuringScan: $skipDuringScan')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    memoryId,
    name,
    frequency,
    offset,
    txTone,
    rxTone,
    memoryGroup,
    offsetKhz,
    skipDuringScan,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChannelMemory &&
          other.memoryId == this.memoryId &&
          other.name == this.name &&
          other.frequency == this.frequency &&
          other.offset == this.offset &&
          other.txTone == this.txTone &&
          other.rxTone == this.rxTone &&
          other.memoryGroup == this.memoryGroup &&
          other.offsetKhz == this.offsetKhz &&
          other.skipDuringScan == this.skipDuringScan);
}

class ChannelMemoriesCompanion extends UpdateCompanion<ChannelMemory> {
  final Value<int> memoryId;
  final Value<String> name;
  final Value<String> frequency;
  final Value<int> offset;
  final Value<String> txTone;
  final Value<String> rxTone;
  final Value<String?> memoryGroup;
  final Value<int> offsetKhz;
  final Value<bool> skipDuringScan;
  const ChannelMemoriesCompanion({
    this.memoryId = const Value.absent(),
    this.name = const Value.absent(),
    this.frequency = const Value.absent(),
    this.offset = const Value.absent(),
    this.txTone = const Value.absent(),
    this.rxTone = const Value.absent(),
    this.memoryGroup = const Value.absent(),
    this.offsetKhz = const Value.absent(),
    this.skipDuringScan = const Value.absent(),
  });
  ChannelMemoriesCompanion.insert({
    this.memoryId = const Value.absent(),
    required String name,
    required String frequency,
    this.offset = const Value.absent(),
    this.txTone = const Value.absent(),
    this.rxTone = const Value.absent(),
    this.memoryGroup = const Value.absent(),
    this.offsetKhz = const Value.absent(),
    this.skipDuringScan = const Value.absent(),
  }) : name = Value(name),
       frequency = Value(frequency);
  static Insertable<ChannelMemory> custom({
    Expression<int>? memoryId,
    Expression<String>? name,
    Expression<String>? frequency,
    Expression<int>? offset,
    Expression<String>? txTone,
    Expression<String>? rxTone,
    Expression<String>? memoryGroup,
    Expression<int>? offsetKhz,
    Expression<bool>? skipDuringScan,
  }) {
    return RawValuesInsertable({
      if (memoryId != null) 'memory_id': memoryId,
      if (name != null) 'name': name,
      if (frequency != null) 'frequency': frequency,
      if (offset != null) 'offset': offset,
      if (txTone != null) 'tx_tone': txTone,
      if (rxTone != null) 'rx_tone': rxTone,
      if (memoryGroup != null) 'memory_group': memoryGroup,
      if (offsetKhz != null) 'offset_khz': offsetKhz,
      if (skipDuringScan != null) 'skip_during_scan': skipDuringScan,
    });
  }

  ChannelMemoriesCompanion copyWith({
    Value<int>? memoryId,
    Value<String>? name,
    Value<String>? frequency,
    Value<int>? offset,
    Value<String>? txTone,
    Value<String>? rxTone,
    Value<String?>? memoryGroup,
    Value<int>? offsetKhz,
    Value<bool>? skipDuringScan,
  }) {
    return ChannelMemoriesCompanion(
      memoryId: memoryId ?? this.memoryId,
      name: name ?? this.name,
      frequency: frequency ?? this.frequency,
      offset: offset ?? this.offset,
      txTone: txTone ?? this.txTone,
      rxTone: rxTone ?? this.rxTone,
      memoryGroup: memoryGroup ?? this.memoryGroup,
      offsetKhz: offsetKhz ?? this.offsetKhz,
      skipDuringScan: skipDuringScan ?? this.skipDuringScan,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (memoryId.present) {
      map['memory_id'] = Variable<int>(memoryId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (frequency.present) {
      map['frequency'] = Variable<String>(frequency.value);
    }
    if (offset.present) {
      map['offset'] = Variable<int>(offset.value);
    }
    if (txTone.present) {
      map['tx_tone'] = Variable<String>(txTone.value);
    }
    if (rxTone.present) {
      map['rx_tone'] = Variable<String>(rxTone.value);
    }
    if (memoryGroup.present) {
      map['memory_group'] = Variable<String>(memoryGroup.value);
    }
    if (offsetKhz.present) {
      map['offset_khz'] = Variable<int>(offsetKhz.value);
    }
    if (skipDuringScan.present) {
      map['skip_during_scan'] = Variable<bool>(skipDuringScan.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChannelMemoriesCompanion(')
          ..write('memoryId: $memoryId, ')
          ..write('name: $name, ')
          ..write('frequency: $frequency, ')
          ..write('offset: $offset, ')
          ..write('txTone: $txTone, ')
          ..write('rxTone: $rxTone, ')
          ..write('memoryGroup: $memoryGroup, ')
          ..write('offsetKhz: $offsetKhz, ')
          ..write('skipDuringScan: $skipDuringScan')
          ..write(')'))
        .toString();
  }
}

class $AppSettingsTableTable extends AppSettingsTable
    with TableInfo<$AppSettingsTableTable, AppSettingsTableData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppSettingsTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [name, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'app_settings_table';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppSettingsTableData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  AppSettingsTableData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppSettingsTableData(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $AppSettingsTableTable createAlias(String alias) {
    return $AppSettingsTableTable(attachedDatabase, alias);
  }
}

class AppSettingsTableData extends DataClass
    implements Insertable<AppSettingsTableData> {
  final String name;
  final String value;
  const AppSettingsTableData({required this.name, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    map['value'] = Variable<String>(value);
    return map;
  }

  AppSettingsTableCompanion toCompanion(bool nullToAbsent) {
    return AppSettingsTableCompanion(name: Value(name), value: Value(value));
  }

  factory AppSettingsTableData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppSettingsTableData(
      name: serializer.fromJson<String>(json['name']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'name': serializer.toJson<String>(name),
      'value': serializer.toJson<String>(value),
    };
  }

  AppSettingsTableData copyWith({String? name, String? value}) =>
      AppSettingsTableData(name: name ?? this.name, value: value ?? this.value);
  AppSettingsTableData copyWithCompanion(AppSettingsTableCompanion data) {
    return AppSettingsTableData(
      name: data.name.present ? data.name.value : this.name,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppSettingsTableData(')
          ..write('name: $name, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(name, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppSettingsTableData &&
          other.name == this.name &&
          other.value == this.value);
}

class AppSettingsTableCompanion extends UpdateCompanion<AppSettingsTableData> {
  final Value<String> name;
  final Value<String> value;
  final Value<int> rowid;
  const AppSettingsTableCompanion({
    this.name = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AppSettingsTableCompanion.insert({
    required String name,
    required String value,
    this.rowid = const Value.absent(),
  }) : name = Value(name),
       value = Value(value);
  static Insertable<AppSettingsTableData> custom({
    Expression<String>? name,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AppSettingsTableCompanion copyWith({
    Value<String>? name,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return AppSettingsTableCompanion(
      name: name ?? this.name,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppSettingsTableCompanion(')
          ..write('name: $name, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ChannelMemoriesTable channelMemories = $ChannelMemoriesTable(
    this,
  );
  late final $AppSettingsTableTable appSettingsTable = $AppSettingsTableTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    channelMemories,
    appSettingsTable,
  ];
}

typedef $$ChannelMemoriesTableCreateCompanionBuilder =
    ChannelMemoriesCompanion Function({
      Value<int> memoryId,
      required String name,
      required String frequency,
      Value<int> offset,
      Value<String> txTone,
      Value<String> rxTone,
      Value<String?> memoryGroup,
      Value<int> offsetKhz,
      Value<bool> skipDuringScan,
    });
typedef $$ChannelMemoriesTableUpdateCompanionBuilder =
    ChannelMemoriesCompanion Function({
      Value<int> memoryId,
      Value<String> name,
      Value<String> frequency,
      Value<int> offset,
      Value<String> txTone,
      Value<String> rxTone,
      Value<String?> memoryGroup,
      Value<int> offsetKhz,
      Value<bool> skipDuringScan,
    });

class $$ChannelMemoriesTableFilterComposer
    extends Composer<_$AppDatabase, $ChannelMemoriesTable> {
  $$ChannelMemoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get memoryId => $composableBuilder(
    column: $table.memoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get frequency => $composableBuilder(
    column: $table.frequency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get offset => $composableBuilder(
    column: $table.offset,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get txTone => $composableBuilder(
    column: $table.txTone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rxTone => $composableBuilder(
    column: $table.rxTone,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get memoryGroup => $composableBuilder(
    column: $table.memoryGroup,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get offsetKhz => $composableBuilder(
    column: $table.offsetKhz,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get skipDuringScan => $composableBuilder(
    column: $table.skipDuringScan,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChannelMemoriesTableOrderingComposer
    extends Composer<_$AppDatabase, $ChannelMemoriesTable> {
  $$ChannelMemoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get memoryId => $composableBuilder(
    column: $table.memoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get frequency => $composableBuilder(
    column: $table.frequency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get offset => $composableBuilder(
    column: $table.offset,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get txTone => $composableBuilder(
    column: $table.txTone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rxTone => $composableBuilder(
    column: $table.rxTone,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get memoryGroup => $composableBuilder(
    column: $table.memoryGroup,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get offsetKhz => $composableBuilder(
    column: $table.offsetKhz,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get skipDuringScan => $composableBuilder(
    column: $table.skipDuringScan,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChannelMemoriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChannelMemoriesTable> {
  $$ChannelMemoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get memoryId =>
      $composableBuilder(column: $table.memoryId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get frequency =>
      $composableBuilder(column: $table.frequency, builder: (column) => column);

  GeneratedColumn<int> get offset =>
      $composableBuilder(column: $table.offset, builder: (column) => column);

  GeneratedColumn<String> get txTone =>
      $composableBuilder(column: $table.txTone, builder: (column) => column);

  GeneratedColumn<String> get rxTone =>
      $composableBuilder(column: $table.rxTone, builder: (column) => column);

  GeneratedColumn<String> get memoryGroup => $composableBuilder(
    column: $table.memoryGroup,
    builder: (column) => column,
  );

  GeneratedColumn<int> get offsetKhz =>
      $composableBuilder(column: $table.offsetKhz, builder: (column) => column);

  GeneratedColumn<bool> get skipDuringScan => $composableBuilder(
    column: $table.skipDuringScan,
    builder: (column) => column,
  );
}

class $$ChannelMemoriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChannelMemoriesTable,
          ChannelMemory,
          $$ChannelMemoriesTableFilterComposer,
          $$ChannelMemoriesTableOrderingComposer,
          $$ChannelMemoriesTableAnnotationComposer,
          $$ChannelMemoriesTableCreateCompanionBuilder,
          $$ChannelMemoriesTableUpdateCompanionBuilder,
          (
            ChannelMemory,
            BaseReferences<_$AppDatabase, $ChannelMemoriesTable, ChannelMemory>,
          ),
          ChannelMemory,
          PrefetchHooks Function()
        > {
  $$ChannelMemoriesTableTableManager(
    _$AppDatabase db,
    $ChannelMemoriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChannelMemoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChannelMemoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChannelMemoriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> memoryId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> frequency = const Value.absent(),
                Value<int> offset = const Value.absent(),
                Value<String> txTone = const Value.absent(),
                Value<String> rxTone = const Value.absent(),
                Value<String?> memoryGroup = const Value.absent(),
                Value<int> offsetKhz = const Value.absent(),
                Value<bool> skipDuringScan = const Value.absent(),
              }) => ChannelMemoriesCompanion(
                memoryId: memoryId,
                name: name,
                frequency: frequency,
                offset: offset,
                txTone: txTone,
                rxTone: rxTone,
                memoryGroup: memoryGroup,
                offsetKhz: offsetKhz,
                skipDuringScan: skipDuringScan,
              ),
          createCompanionCallback:
              ({
                Value<int> memoryId = const Value.absent(),
                required String name,
                required String frequency,
                Value<int> offset = const Value.absent(),
                Value<String> txTone = const Value.absent(),
                Value<String> rxTone = const Value.absent(),
                Value<String?> memoryGroup = const Value.absent(),
                Value<int> offsetKhz = const Value.absent(),
                Value<bool> skipDuringScan = const Value.absent(),
              }) => ChannelMemoriesCompanion.insert(
                memoryId: memoryId,
                name: name,
                frequency: frequency,
                offset: offset,
                txTone: txTone,
                rxTone: rxTone,
                memoryGroup: memoryGroup,
                offsetKhz: offsetKhz,
                skipDuringScan: skipDuringScan,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChannelMemoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChannelMemoriesTable,
      ChannelMemory,
      $$ChannelMemoriesTableFilterComposer,
      $$ChannelMemoriesTableOrderingComposer,
      $$ChannelMemoriesTableAnnotationComposer,
      $$ChannelMemoriesTableCreateCompanionBuilder,
      $$ChannelMemoriesTableUpdateCompanionBuilder,
      (
        ChannelMemory,
        BaseReferences<_$AppDatabase, $ChannelMemoriesTable, ChannelMemory>,
      ),
      ChannelMemory,
      PrefetchHooks Function()
    >;
typedef $$AppSettingsTableTableCreateCompanionBuilder =
    AppSettingsTableCompanion Function({
      required String name,
      required String value,
      Value<int> rowid,
    });
typedef $$AppSettingsTableTableUpdateCompanionBuilder =
    AppSettingsTableCompanion Function({
      Value<String> name,
      Value<String> value,
      Value<int> rowid,
    });

class $$AppSettingsTableTableFilterComposer
    extends Composer<_$AppDatabase, $AppSettingsTableTable> {
  $$AppSettingsTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AppSettingsTableTableOrderingComposer
    extends Composer<_$AppDatabase, $AppSettingsTableTable> {
  $$AppSettingsTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AppSettingsTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $AppSettingsTableTable> {
  $$AppSettingsTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$AppSettingsTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AppSettingsTableTable,
          AppSettingsTableData,
          $$AppSettingsTableTableFilterComposer,
          $$AppSettingsTableTableOrderingComposer,
          $$AppSettingsTableTableAnnotationComposer,
          $$AppSettingsTableTableCreateCompanionBuilder,
          $$AppSettingsTableTableUpdateCompanionBuilder,
          (
            AppSettingsTableData,
            BaseReferences<
              _$AppDatabase,
              $AppSettingsTableTable,
              AppSettingsTableData
            >,
          ),
          AppSettingsTableData,
          PrefetchHooks Function()
        > {
  $$AppSettingsTableTableTableManager(
    _$AppDatabase db,
    $AppSettingsTableTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AppSettingsTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AppSettingsTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AppSettingsTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> name = const Value.absent(),
                Value<String> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AppSettingsTableCompanion(
                name: name,
                value: value,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String name,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => AppSettingsTableCompanion.insert(
                name: name,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AppSettingsTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AppSettingsTableTable,
      AppSettingsTableData,
      $$AppSettingsTableTableFilterComposer,
      $$AppSettingsTableTableOrderingComposer,
      $$AppSettingsTableTableAnnotationComposer,
      $$AppSettingsTableTableCreateCompanionBuilder,
      $$AppSettingsTableTableUpdateCompanionBuilder,
      (
        AppSettingsTableData,
        BaseReferences<
          _$AppDatabase,
          $AppSettingsTableTable,
          AppSettingsTableData
        >,
      ),
      AppSettingsTableData,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ChannelMemoriesTableTableManager get channelMemories =>
      $$ChannelMemoriesTableTableManager(_db, _db.channelMemories);
  $$AppSettingsTableTableTableManager get appSettingsTable =>
      $$AppSettingsTableTableTableManager(_db, _db.appSettingsTable);
}
