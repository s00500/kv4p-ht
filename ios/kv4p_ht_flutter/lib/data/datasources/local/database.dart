import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

part 'database.g.dart';

/// Channel memories table
class ChannelMemories extends Table {
  IntColumn get memoryId => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get frequency => text()(); // Format: "xxx.xxxx"
  IntColumn get offset =>
      integer().withDefault(const Constant(0))(); // 0=none, 1=down, 2=up
  TextColumn get txTone => text().withDefault(const Constant('None'))();
  TextColumn get rxTone => text().withDefault(const Constant('None'))();
  TextColumn get memoryGroup => text().nullable()();
  IntColumn get offsetKhz => integer().withDefault(const Constant(600))();
  BoolColumn get skipDuringScan =>
      boolean().withDefault(const Constant(false))();
}

/// App settings table (key-value store)
class AppSettingsTable extends Table {
  TextColumn get name => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {name};
}

@DriftDatabase(tables: [ChannelMemories, AppSettingsTable])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  // ============ Channel Memory Operations ============

  Future<List<ChannelMemory>> getAllMemories() => select(channelMemories).get();

  Future<List<ChannelMemory>> getMemoriesByGroup(String group) {
    return (select(channelMemories)..where((t) => t.memoryGroup.equals(group)))
        .get();
  }

  Future<List<String>> getGroups() async {
    final query = selectOnly(channelMemories, distinct: true)
      ..addColumns([channelMemories.memoryGroup]);
    final results = await query.get();
    return results
        .map((row) => row.read(channelMemories.memoryGroup))
        .whereType<String>()
        .where((g) => g.isNotEmpty)
        .toList();
  }

  Future<int> insertMemory(ChannelMemoriesCompanion memory) {
    return into(channelMemories).insert(memory);
  }

  Future<bool> updateMemory(ChannelMemory memory) {
    return update(channelMemories).replace(memory);
  }

  Future<int> deleteMemory(int id) {
    return (delete(channelMemories)..where((t) => t.memoryId.equals(id))).go();
  }

  // ============ Settings Operations ============

  Future<String?> getSetting(String name) async {
    final query = select(appSettingsTable)
      ..where((t) => t.name.equals(name));
    final result = await query.getSingleOrNull();
    return result?.value;
  }

  Future<void> setSetting(String name, String value) async {
    await into(appSettingsTable).insertOnConflictUpdate(
      AppSettingsTableCompanion(
        name: Value(name),
        value: Value(value),
      ),
    );
  }

  Future<Map<String, String>> getAllSettings() async {
    final results = await select(appSettingsTable).get();
    return {for (var r in results) r.name: r.value};
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'kv4p_ht.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
