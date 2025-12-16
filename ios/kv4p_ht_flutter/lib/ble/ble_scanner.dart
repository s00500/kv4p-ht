import 'dart:async';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:kv4p_ht/core/constants/ble_constants.dart';

/// Discovered KV4P-HT device
class Kv4pDevice {
  final String id;
  final String name;
  final int rssi;

  const Kv4pDevice({
    required this.id,
    required this.name,
    required this.rssi,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Kv4pDevice &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// BLE scanner for discovering KV4P-HT devices
class BleScanner {
  final FlutterReactiveBle _ble = FlutterReactiveBle();

  StreamSubscription<DiscoveredDevice>? _scanSubscription;
  final _devicesController = StreamController<List<Kv4pDevice>>.broadcast();
  final _scanningController = StreamController<bool>.broadcast();

  final Map<String, Kv4pDevice> _discoveredDevices = {};
  bool _isScanning = false;

  /// Stream of discovered devices
  Stream<List<Kv4pDevice>> get devices => _devicesController.stream;

  /// Stream of scanning state
  Stream<bool> get isScanning => _scanningController.stream;

  /// Current discovered devices
  List<Kv4pDevice> get currentDevices => _discoveredDevices.values.toList();

  /// Start scanning for KV4P-HT devices
  void startScan() {
    if (_isScanning) return;

    _discoveredDevices.clear();
    _devicesController.add([]);
    _isScanning = true;
    _scanningController.add(true);

    _scanSubscription = _ble.scanForDevices(
      withServices: [Uuid.parse(BleConstants.serviceUuid)],
      scanMode: ScanMode.lowLatency,
    ).listen(
      (device) {
        final kv4pDevice = Kv4pDevice(
          id: device.id,
          name: device.name.isNotEmpty ? device.name : BleConstants.deviceName,
          rssi: device.rssi,
        );

        _discoveredDevices[device.id] = kv4pDevice;
        _devicesController.add(_discoveredDevices.values.toList());
      },
      onError: (error) {
        // Handle scan errors
        stopScan();
      },
    );

    // Auto-stop after scan duration
    Future.delayed(BleConstants.scanDuration, () {
      stopScan();
    });
  }

  /// Stop scanning
  void stopScan() {
    _scanSubscription?.cancel();
    _scanSubscription = null;
    _isScanning = false;
    _scanningController.add(false);
  }

  /// Dispose resources
  void dispose() {
    stopScan();
    _devicesController.close();
    _scanningController.close();
  }
}
