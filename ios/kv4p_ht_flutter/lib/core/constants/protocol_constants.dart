import 'dart:typed_data';

/// Protocol constants for KV4P-HT communication
/// Based on protocol.h from ESP32 firmware
class ProtocolConstants {
  ProtocolConstants._();

  /// Command delimiter: 0xDEADBEEF
  static final Uint8List commandDelimiter =
      Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]);

  /// Maximum transmission unit for protocol
  static const int protoMtu = 2048;

  /// Delimiter length
  static const int delimiterLength = 4;

  /// Header size: delimiter(4) + command(1) + paramLen(2) = 7 bytes
  static const int headerSize = 7;

  /// Feature flags from VERSION response
  static const int featureHasHl = 1 << 0;
  static const int featureHasPhyPtt = 1 << 1;
}

/// Commands sent from app to ESP32 (RcvCommand in firmware)
enum SendCommand {
  pttDown(0x01),
  pttUp(0x02),
  group(0x03),
  filters(0x04),
  stop(0x05),
  config(0x06),
  txAudio(0x07),
  highLow(0x08),
  rssi(0x09),
  aprs(0x0A),  // Send AX.25 frame, ESP32 generates AFSK
  m17Start(0x0B), // firmware 19+: key up for an M17 voice stream (struct M17Start)
  m17Voice(0x0C), // firmware 19+: n x 16-byte M17 stream payloads (40 ms Codec2 3200 each)
  m17End(0x0D); // firmware 19+: end the M17 stream after the queued payloads

  final int value;
  const SendCommand(this.value);
}

/// Commands sent from ESP32 to app (SndCommand in firmware)
enum ReceiveCommand {
  sMeterReport(0x53),
  physPttDown(0x44),
  physPttUp(0x55),
  debugInfo(0x01),
  debugError(0x02),
  debugWarn(0x03),
  debugDebug(0x04),
  debugTrace(0x05),
  hello(0x06),
  rxAudio(0x07),
  version(0x08),
  windowUpdate(0x09),
  aprsTxDone(0x0A), // firmware 18+: COMMAND_HOST_APRS transmission finished (param: 1 = sent, 0 = rejected)
  m17TxDone(0x0B); // firmware 19+: M17 transmission finished or rejected (struct M17TxDone)

  final int value;
  const ReceiveCommand(this.value);

  static ReceiveCommand? fromValue(int value) {
    for (final cmd in ReceiveCommand.values) {
      if (cmd.value == value) return cmd;
    }
    return null;
  }
}

/// Filter flags bitmask
class FilterFlags {
  FilterFlags._();

  static const int preEmphasis = 1 << 0;
  static const int highPass = 1 << 1;
  static const int lowPass = 1 << 2;
}

/// RF Module type from VERSION response
enum RfModuleType {
  vhf(0),
  uhf(1);

  final int value;
  const RfModuleType(this.value);

  static RfModuleType fromValue(int value) {
    return value == 1 ? RfModuleType.uhf : RfModuleType.vhf;
  }
}
