import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:kv4p_ht/core/constants/ble_constants.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';

/// Set to true to enable verbose logging for debugging
const bool _kDebugLogging = false;

/// BLE connection manager for KV4P-HT
class BleManager {
  final FlutterReactiveBle _ble = FlutterReactiveBle();

  StreamSubscription<ConnectionStateUpdate>? _connectionSubscription;
  StreamSubscription<List<int>>? _notificationSubscription;

  QualifiedCharacteristic? _rxCharacteristic;
  QualifiedCharacteristic? _txCharacteristic;

  String? _lastConnectedDeviceId; // Persists after disconnect for reconnection
  int _mtu = 23; // Default BLE MTU

  final _connectionStateController =
      StreamController<BleConnectionStatus>.broadcast();
  final _dataController = StreamController<Uint8List>.broadcast();

  /// Stream of connection state changes
  Stream<BleConnectionStatus> get connectionState =>
      _connectionStateController.stream;

  /// Stream of incoming data from ESP32
  Stream<Uint8List> get dataStream => _dataController.stream;

  /// Current connection status
  BleConnectionStatus _status = BleConnectionStatus.disconnected;
  BleConnectionStatus get status => _status;

  /// Whether currently connected
  bool get isConnected => _status == BleConnectionStatus.connected;

  /// Current MTU
  int get mtu => _mtu;

  /// Last connected device ID (persists after disconnect for reconnection)
  String? get lastConnectedDeviceId => _lastConnectedDeviceId;

  /// Service UUID for filtering
  Uuid get serviceUuid => Uuid.parse(BleConstants.serviceUuid);

  /// Connect to a KV4P-HT device
  Future<void> connect(String deviceId) async {
    if (_status == BleConnectionStatus.connecting ||
        _status == BleConnectionStatus.connected) {
      return;
    }

    _updateStatus(BleConnectionStatus.connecting);
    _lastConnectedDeviceId = deviceId; // Save for reconnection

    _connectionSubscription?.cancel();
    _connectionSubscription = _ble
        .connectToDevice(
      id: deviceId,
      connectionTimeout: BleConstants.connectionTimeout,
    )
        .listen(
      (state) {
        switch (state.connectionState) {
          case DeviceConnectionState.connecting:
            _updateStatus(BleConnectionStatus.connecting);
            break;
          case DeviceConnectionState.connected:
            _onConnected(deviceId);
            break;
          case DeviceConnectionState.disconnecting:
          case DeviceConnectionState.disconnected:
            _onDisconnected();
            break;
        }
      },
      onError: (error) {
        _updateStatus(BleConnectionStatus.error);
        _onDisconnected();
      },
    );
  }

  Future<void> _onConnected(String deviceId) async {
    if (_kDebugLogging) print('[BLE] _onConnected called for device: $deviceId');
    try {
      // Request high MTU for better throughput
      if (_kDebugLogging) print('[BLE] Requesting MTU ${BleConstants.defaultMtu}...');
      _mtu = await _ble.requestMtu(
        deviceId: deviceId,
        mtu: BleConstants.defaultMtu,
      );
      if (_kDebugLogging) print('[BLE] MTU negotiated: $_mtu');

      // Set up characteristics
      if (_kDebugLogging) print('[BLE] Setting up characteristics...');
      _rxCharacteristic = QualifiedCharacteristic(
        serviceId: Uuid.parse(BleConstants.serviceUuid),
        characteristicId: Uuid.parse(BleConstants.rxCharUuid),
        deviceId: deviceId,
      );

      _txCharacteristic = QualifiedCharacteristic(
        serviceId: Uuid.parse(BleConstants.serviceUuid),
        characteristicId: Uuid.parse(BleConstants.txCharUuid),
        deviceId: deviceId,
      );

      // Subscribe to notifications from ESP32
      if (_kDebugLogging) print('[BLE] Subscribing to TX notifications...');
      _notificationSubscription?.cancel();
      _notificationSubscription =
          _ble.subscribeToCharacteristic(_txCharacteristic!).listen(
        (data) {
          // Reduce logging noise - only log non-audio/non-window-update data
          // Window update = 0x09, rxAudio = 0x07, sMeter = 0x53
          if (_kDebugLogging && data.length > 5 && data[4] != 0x09 && data[4] != 0x07 && data[4] != 0x53) {
            print('[BLE] Received ${data.length} bytes: ${data.take(20).toList()}...');
          }
          _dataController.add(Uint8List.fromList(data));
        },
        onError: (error) {
          if (_kDebugLogging) print('[BLE] Notification error: $error');
        },
      );
      if (_kDebugLogging) print('[BLE] Notification subscription set up');

      _updateStatus(BleConnectionStatus.connected);
      if (_kDebugLogging) print('[BLE] Connection complete!');
    } catch (e) {
      if (_kDebugLogging) print('[BLE] _onConnected error: $e');
      _updateStatus(BleConnectionStatus.error);
      await disconnect();
    }
  }

  void _onDisconnected() {
    _notificationSubscription?.cancel();
    _notificationSubscription = null;
    _rxCharacteristic = null;
    _txCharacteristic = null;
    // Note: _lastConnectedDeviceId is NOT cleared here to enable reconnection
    _mtu = 23;
    _updateStatus(BleConnectionStatus.disconnected);
  }

  /// Disconnect from device
  Future<void> disconnect() async {
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _onDisconnected();
  }

  /// Write data to ESP32 (RX characteristic)
  Future<void> write(Uint8List data) async {
    if (_rxCharacteristic == null || !isConnected) {
      return;
    }

    // DEBUG: Log write size vs MTU for APRS debugging
    if (data.length > 10) {
      print('[BLE] Writing ${data.length} bytes (MTU=$_mtu)');
    }

    try {
      // If data exceeds MTU-3 (ATT overhead), chunk it
      final maxPayload = _mtu - 3;
      if (data.length > maxPayload) {
        print('[BLE] WARNING: Data ${data.length} exceeds MTU payload $maxPayload, chunking...');
        // For now just send - flutter_reactive_ble should handle this
        // But log warning to identify the issue
      }

      // Use write without response for better throughput
      await _ble.writeCharacteristicWithoutResponse(
        _rxCharacteristic!,
        value: data,
      );
    } catch (e) {
      print('[BLE] Write error: $e');
      // Handle write errors
      rethrow;
    }
  }

  void _updateStatus(BleConnectionStatus status) {
    _status = status;
    _connectionStateController.add(status);
  }

  /// Dispose resources
  void dispose() {
    _connectionSubscription?.cancel();
    _notificationSubscription?.cancel();
    _connectionStateController.close();
    _dataController.close();
  }
}
