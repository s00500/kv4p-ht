/// BLE constants for KV4P-HT communication
/// Based on transport_ble.h from ESP32 firmware
class BleConstants {
  BleConstants._();

  /// KV4P BLE Service UUID
  static const String serviceUuid = '12345678-1234-5678-1234-56789abcdef0';

  /// RX Characteristic UUID - Phone writes to ESP32
  static const String rxCharUuid = '12345678-1234-5678-1234-56789abcdef1';

  /// TX Characteristic UUID - ESP32 notifies phone
  static const String txCharUuid = '12345678-1234-5678-1234-56789abcdef2';

  /// BLE device name advertised by ESP32
  static const String deviceName = 'KV4P-HT';

  /// Default MTU size (max 517 for BLE 4.2)
  static const int defaultMtu = 512;

  /// Connection timeout
  static const Duration connectionTimeout = Duration(seconds: 10);

  /// Scan duration
  static const Duration scanDuration = Duration(seconds: 10);
}
