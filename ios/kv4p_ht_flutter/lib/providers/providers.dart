import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/ble/ble_manager.dart';
import 'package:kv4p_ht/ble/ble_scanner.dart';
import 'package:kv4p_ht/data/datasources/local/database.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';

// ============ Core Providers ============

/// Database provider
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(() => db.close());
  return db;
});

/// BLE Scanner provider
final bleScannerProvider = Provider<BleScanner>((ref) {
  final scanner = BleScanner();
  ref.onDispose(() => scanner.dispose());
  return scanner;
});

/// BLE Manager provider
final bleManagerProvider = Provider<BleManager>((ref) {
  final manager = BleManager();
  ref.onDispose(() => manager.dispose());
  return manager;
});

/// Radio Service provider
final radioServiceProvider = Provider<RadioService>((ref) {
  final bleManager = ref.watch(bleManagerProvider);
  final service = RadioService(bleManager);
  ref.onDispose(() => service.dispose());
  return service;
});

// ============ State Providers ============

/// BLE connection status stream
final connectionStatusProvider = StreamProvider<BleConnectionStatus>((ref) {
  final bleManager = ref.watch(bleManagerProvider);
  return bleManager.connectionState;
});

/// Discovered BLE devices stream
final discoveredDevicesProvider = StreamProvider<List<Kv4pDevice>>((ref) {
  final scanner = ref.watch(bleScannerProvider);
  return scanner.devices;
});

/// Scanner state stream
final isScanningProvider = StreamProvider<bool>((ref) {
  final scanner = ref.watch(bleScannerProvider);
  return scanner.isScanning;
});

/// Radio mode stream
final radioModeProvider = StreamProvider<RadioMode>((ref) {
  final radioService = ref.watch(radioServiceProvider);
  return radioService.modeStream;
});

/// S-meter stream
final sMeterProvider = StreamProvider<int>((ref) {
  final radioService = ref.watch(radioServiceProvider);
  return radioService.sMeterStream;
});

/// Firmware version stream
final firmwareVersionProvider = StreamProvider<FirmwareVersion?>((ref) {
  final radioService = ref.watch(radioServiceProvider);
  return radioService.versionStream;
});

/// Physical PTT button stream
final physPttProvider = StreamProvider<bool>((ref) {
  final radioService = ref.watch(radioServiceProvider);
  return radioService.physPttStream;
});

// ============ Database Providers ============

/// All channel memories
final channelMemoriesProvider = FutureProvider<List<ChannelMemory>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.getAllMemories();
});

/// Memory groups
final memoryGroupsProvider = FutureProvider<List<String>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.getGroups();
});

// ============ State Notifiers ============

/// Current frequency state
final currentFrequencyProvider =
    StateProvider<String>((ref) => '146.5200');

/// Current memory name state
final currentMemoryNameProvider =
    StateProvider<String>((ref) => 'Simplex');

/// High power state
final isHighPowerProvider = StateProvider<bool>((ref) => true);

/// Selected group state
final selectedGroupProvider = StateProvider<String?>((ref) => null);

// ============ Audio Providers ============

/// Audio service provider
final audioServiceProvider = Provider<AudioService>((ref) {
  final service = AudioService();
  ref.onDispose(() => service.dispose());
  return service;
});
