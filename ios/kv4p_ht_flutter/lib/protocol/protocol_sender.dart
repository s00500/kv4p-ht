import 'dart:typed_data';
import 'package:kv4p_ht/core/constants/protocol_constants.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';

/// Set to true to enable verbose logging for debugging
const bool _kDebugLogging = false;

/// Function type for sending data over BLE
typedef BleWriteFunction = Future<void> Function(Uint8List data);

/// Protocol sender for KV4P-HT commands
/// Ported from Protocol.java Sender class
class ProtocolSender {
  final BleWriteFunction _write;

  ProtocolSender(this._write);

  /// Build a command frame with optional parameters
  Uint8List _buildFrame(SendCommand command, [Uint8List? params]) {
    final paramLen = params?.length ?? 0;
    final frameSize = ProtocolConstants.headerSize + paramLen;
    final buffer = ByteData(frameSize);
    int offset = 0;

    // Delimiter: 0xDEADBEEF
    for (final b in ProtocolConstants.commandDelimiter) {
      buffer.setUint8(offset++, b);
    }

    // Command byte
    buffer.setUint8(offset++, command.value);

    // Param length (2 bytes, little-endian)
    buffer.setUint16(offset, paramLen, Endian.little);
    offset += 2;

    // Copy params if any
    if (params != null) {
      for (final b in params) {
        buffer.setUint8(offset++, b);
      }
    }

    return buffer.buffer.asUint8List();
  }

  /// Send a command with optional parameters
  Future<void> sendCommand(SendCommand command, [Uint8List? params]) async {
    final frame = _buildFrame(command, params);
    // Only log non-audio commands to reduce noise
    if (_kDebugLogging && command != SendCommand.txAudio) {
      print('[SENDER] Sending ${command.name} (0x${command.value.toRadixString(16)}), frame: ${frame.length} bytes');
    }
    await _write(frame);
    if (_kDebugLogging && command != SendCommand.txAudio) {
      print('[SENDER] ${command.name} sent');
    }
  }

  // ============ Convenience methods ============

  /// Send PTT Down (start transmitting)
  Future<void> pttDown() => sendCommand(SendCommand.pttDown);

  /// Send PTT Up (stop transmitting)
  Future<void> pttUp() => sendCommand(SendCommand.pttUp);

  /// Send STOP command
  Future<void> stop() => sendCommand(SendCommand.stop);

  /// Send CONFIG command to initialize radio
  /// Returns VERSION response from radio
  Future<void> sendConfig(bool isHighPower) {
    final params = Uint8List.fromList([isHighPower ? 1 : 0]);
    return sendCommand(SendCommand.config, params);
  }

  /// Send GROUP command to set frequency and parameters
  Future<void> sendGroup(RadioGroup group) {
    final buffer = ByteData(12);

    // Bandwidth (1 byte)
    buffer.setUint8(0, group.bandwidth);

    // TX frequency (4 bytes, float, little-endian)
    buffer.setFloat32(1, group.txFreq, Endian.little);

    // RX frequency (4 bytes, float, little-endian)
    buffer.setFloat32(5, group.rxFreq, Endian.little);

    // CTCSS TX tone code (1 byte)
    buffer.setUint8(9, group.ctcssTx);

    // Squelch (1 byte)
    buffer.setUint8(10, group.squelch);

    // CTCSS RX tone code (1 byte)
    buffer.setUint8(11, group.ctcssRx);

    return sendCommand(SendCommand.group, buffer.buffer.asUint8List());
  }

  /// Send FILTERS command
  Future<void> sendFilters({
    bool preEmphasis = false,
    bool highPass = false,
    bool lowPass = false,
  }) {
    int flags = 0;
    if (preEmphasis) flags |= FilterFlags.preEmphasis;
    if (highPass) flags |= FilterFlags.highPass;
    if (lowPass) flags |= FilterFlags.lowPass;

    final params = Uint8List.fromList([flags]);
    return sendCommand(SendCommand.filters, params);
  }

  /// Send High/Low power command
  Future<void> sendHighLow(bool isHigh) {
    final params = Uint8List.fromList([isHigh ? 1 : 0]);
    return sendCommand(SendCommand.highLow, params);
  }

  /// Enable/disable RSSI (S-meter) reports
  Future<void> sendRssiEnable(bool enable) {
    final params = Uint8List.fromList([enable ? 1 : 0]);
    return sendCommand(SendCommand.rssi, params);
  }

  /// Send TX audio data (Opus encoded)
  Future<void> sendTxAudio(Uint8List opusData) {
    return sendCommand(SendCommand.txAudio, opusData);
  }

  /// Send APRS packet (AX.25 frame with CRC)
  /// ESP32 will generate AFSK audio and transmit automatically
  Future<void> sendAprsPacket(Uint8List ax25Frame) {
    return sendCommand(SendCommand.aprs, ax25Frame);
  }
}
