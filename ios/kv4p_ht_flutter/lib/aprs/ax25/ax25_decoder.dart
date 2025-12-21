import 'dart:typed_data';
import 'ax25_packet.dart';
import 'crc_ccitt.dart';

/// AX.25 frame decoder
/// Validates and parses raw bytes from AFSK demodulator
class Ax25Decoder {
  Ax25Decoder._();

  /// Decode raw bytes (with FCS) into an AX.25 packet
  /// Returns null if frame is invalid
  static Ax25Packet? decode(Uint8List bytes) {
    // Minimum size: dest(7) + src(7) + ctrl(1) + pid(1) + fcs(2) = 18
    if (bytes.length < 18) {
      return null;
    }

    // Validate CRC
    if (!CrcCcitt.validate(bytes)) {
      return null;
    }

    try {
      return Ax25Packet.fromBytes(bytes);
    } catch (e) {
      return null;
    }
  }

  /// Validate frame CRC without parsing
  static bool validateCrc(Uint8List bytes) {
    return CrcCcitt.validate(bytes);
  }

  /// Extract source callsign from raw bytes (quick parse)
  static String? extractSource(Uint8List bytes) {
    if (bytes.length < 14) return null;
    try {
      return _parseCallsign(bytes, 7);
    } catch (e) {
      return null;
    }
  }

  /// Extract destination callsign from raw bytes (quick parse)
  static String? extractDestination(Uint8List bytes) {
    if (bytes.length < 7) return null;
    try {
      return _parseCallsign(bytes, 0);
    } catch (e) {
      return null;
    }
  }

  /// Parse callsign at given offset
  static String _parseCallsign(Uint8List bytes, int offset) {
    final buffer = StringBuffer();

    for (int i = 0; i < 6; i++) {
      int c = (bytes[offset + i] & 0xFF) >> 1;
      if (c != 0x20) {
        buffer.writeCharCode(c);
      }
    }

    int ssid = ((bytes[offset + 6] & 0xFF) >> 1) & 0x0F;
    if (ssid != 0) {
      buffer.write('-$ssid');
    }

    return buffer.toString();
  }

  /// Check if this is a valid UI frame
  static bool isUIFrame(Uint8List bytes) {
    // Find control byte position (after addresses)
    int offset = 14; // dest + source

    // Skip digipeaters
    while (offset + 7 <= bytes.length - 2 && (bytes[offset - 1] & 0x01) == 0) {
      if (offset > 14 + 8 * 7) break; // Max 8 digipeaters
      offset += 7;
    }

    if (offset >= bytes.length - 2) return false;

    final control = bytes[offset];
    final pid = bytes[offset + 1];

    return control == 0x03 && pid == 0xF0;
  }
}
