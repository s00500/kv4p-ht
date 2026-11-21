import 'dart:typed_data';
import 'crc_ccitt.dart';

/// AX.25 packet structure
/// Represents an AX.25 UI (Unnumbered Information) frame
class Ax25Packet {
  /// Destination callsign (e.g., "APRS" or "N0CALL-5")
  final String destination;

  /// Source callsign (e.g., "N0CALL-7")
  final String source;

  /// Digipeater path (e.g., ["WIDE1-1", "WIDE2-2"])
  final List<String> path;

  /// Control field (default 0x03 for UI frame)
  final int control;

  /// Protocol ID (default 0xF0 for no Layer 3)
  final int pid;

  /// Information field (payload)
  final Uint8List payload;

  /// Raw frame bytes (without HDLC flags, with FCS)
  Uint8List? _rawBytes;

  Ax25Packet({
    required this.destination,
    required this.source,
    this.path = const [],
    this.control = 0x03,
    this.pid = 0xF0,
    required this.payload,
  });

  /// Create from raw bytes (after AFSK demodulation, includes FCS)
  factory Ax25Packet.fromBytes(Uint8List bytes) {
    if (bytes.length < 18) {
      throw FormatException('Packet too short: ${bytes.length} bytes');
    }

    // Validate CRC
    if (!CrcCcitt.validate(bytes)) {
      throw FormatException('Invalid CRC');
    }

    // Parse addresses
    int offset = 0;

    final destination = _parseCallsign(bytes, offset);
    offset += 7;

    final source = _parseCallsign(bytes, offset);
    offset += 7;

    // Parse path (repeaters)
    final path = <String>[];
    while (offset + 7 <= bytes.length - 2 && (bytes[offset - 1] & 0x01) == 0) {
      if (path.length >= 8) break; // Max 8 digipeaters
      path.add(_parseCallsign(bytes, offset));
      offset += 7;
    }

    // Control and PID
    if (offset + 2 > bytes.length - 2) {
      throw FormatException('Packet truncated at control/PID');
    }
    final control = bytes[offset++];
    final pid = bytes[offset++];

    // Payload (excluding 2-byte FCS)
    final payloadLength = bytes.length - offset - 2;
    final payload = Uint8List.sublistView(bytes, offset, offset + payloadLength);

    return Ax25Packet(
      destination: destination,
      source: source,
      path: path,
      control: control,
      pid: pid,
      payload: payload,
    ).._rawBytes = bytes;
  }

  /// Get raw frame bytes with FCS (builds if not cached)
  Uint8List get rawBytes {
    _rawBytes ??= _buildFrame();
    return _rawBytes!;
  }

  /// Get raw bytes without FCS
  Uint8List get rawBytesWithoutFcs {
    final full = rawBytes;
    return Uint8List.sublistView(full, 0, full.length - 2);
  }

  /// Build the frame bytes
  Uint8List _buildFrame() {
    // Calculate size: dest(7) + src(7) + path(7*n) + ctrl(1) + pid(1) + payload
    final frameSize = 7 + 7 + (path.length * 7) + 1 + 1 + payload.length;
    final bytes = Uint8List(frameSize);
    int offset = 0;

    // Destination
    _encodeCallsign(bytes, offset, destination, false);
    offset += 7;

    // Source (last if no path)
    _encodeCallsign(bytes, offset, source, path.isEmpty);
    offset += 7;

    // Path
    for (int i = 0; i < path.length; i++) {
      _encodeCallsign(bytes, offset, path[i], i == path.length - 1);
      offset += 7;
    }

    // Control and PID
    bytes[offset++] = control;
    bytes[offset++] = pid;

    // Payload
    bytes.setRange(offset, offset + payload.length, payload);

    // Append FCS
    return CrcCcitt.appendFcs(bytes);
  }

  /// Encode a callsign into 7 bytes
  static void _encodeCallsign(Uint8List bytes, int offset, String call, bool isLast) {
    // A trailing '*' marks a digipeater that has repeated the frame (H-bit)
    final hasBeenRepeated = call.endsWith('*');
    if (hasBeenRepeated) call = call.substring(0, call.length - 1);

    // Parse callsign and SSID
    String baseCall = call;
    int ssid = 0;

    final dashIndex = call.indexOf('-');
    if (dashIndex >= 0) {
      baseCall = call.substring(0, dashIndex);
      final ssidStr = call.substring(dashIndex + 1);
      ssid = int.tryParse(ssidStr) ?? 0;
      if (ssid < 0 || ssid > 15) ssid = 0;
    }

    // Encode 6 characters (left-shifted, space-padded)
    for (int i = 0; i < 6; i++) {
      int c;
      if (i < baseCall.length) {
        final char = baseCall[i].toUpperCase();
        c = char.codeUnitAt(0);
        // Only alphanumeric allowed
        if (!_isAlphanumeric(c)) c = 0x20; // space
      } else {
        c = 0x20; // space padding
      }
      bytes[offset + i] = (c << 1) & 0xFF;
    }

    // SSID byte: H/C-bit | 0x60 | (ssid << 1) | (last ? 0x01 : 0x00)
    bytes[offset + 6] = ((hasBeenRepeated ? 0x80 : 0x00) |
            (ssid << 1) |
            0x60 |
            (isLast ? 0x01 : 0x00)) &
        0xFF;
  }

  /// Parse a callsign from 7 bytes
  static String _parseCallsign(Uint8List bytes, int offset) {
    final buffer = StringBuffer();

    // Parse 6 characters
    for (int i = 0; i < 6; i++) {
      int c = (bytes[offset + i] & 0xFF) >> 1;
      if (c != 0x20) {
        // Not a space
        buffer.writeCharCode(c);
      }
    }

    // Parse SSID
    int ssid = ((bytes[offset + 6] & 0xFF) >> 1) & 0x0F;
    if (ssid != 0) {
      buffer.write('-$ssid');
    }

    return buffer.toString();
  }

  static bool _isAlphanumeric(int charCode) {
    return (charCode >= 0x30 && charCode <= 0x39) || // 0-9
        (charCode >= 0x41 && charCode <= 0x5A) || // A-Z
        (charCode >= 0x61 && charCode <= 0x7A); // a-z
  }

  /// Human-readable representation
  @override
  String toString() {
    final pathStr = path.isEmpty ? '' : ' via ${path.join(',')}';
    final payloadStr = String.fromCharCodes(payload);
    return '$source>$destination$pathStr:$payloadStr';
  }

  /// Check if this is a valid UI frame
  bool get isUIFrame => control == 0x03 && pid == 0xF0;
}
