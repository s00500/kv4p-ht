import 'dart:typed_data';

/// APRS/AX.25 Callsign with optional SSID
///
/// Handles parsing and encoding of amateur radio callsigns with
/// Secondary Station Identifier (SSID) suffixes (0-15).
class Callsign {
  /// The base callsign (e.g., "N0CALL")
  final String callsign;

  /// The SSID (0-15), empty string means SSID 0
  final String ssid;

  /// Create from string format "CALL" or "CALL-SSID"
  Callsign(String call) : callsign = _parseCallsign(call), ssid = _parseSsid(call);

  /// Create from raw AX.25 bytes at given offset
  Callsign.fromBytes(Uint8List data, int offset)
      : callsign = _decodeCallsign(data, offset),
        ssid = _decodeSsid(data, offset);

  /// Create with explicit callsign and SSID
  Callsign.withSsid(this.callsign, int ssidValue)
      : ssid = ssidValue == 0 ? '' : ssidValue.toString();

  static String _parseCallsign(String call) {
    final parts = call.split('-');
    return parts[0].toUpperCase();
  }

  static String _parseSsid(String call) {
    final parts = call.split('-');
    return parts.length > 1 ? parts[1] : '';
  }

  static String _decodeCallsign(Uint8List data, int offset) {
    final buffer = StringBuffer();
    for (int i = 0; i < 6; i++) {
      final c = (data[offset + i] & 0xFF) >> 1;
      if (c != 0x20) {
        // Skip space padding
        buffer.writeCharCode(c);
      }
    }
    return buffer.toString().trim();
  }

  static String _decodeSsid(Uint8List data, int offset) {
    final ssidByte = data[offset + 6] & 0xFF;
    final ssidVal = (ssidByte & 0x1E) >> 1;
    return ssidVal != 0 ? ssidVal.toString() : '';
  }

  /// Get the numeric SSID value (0-15)
  int get ssidValue {
    if (ssid.isEmpty) return 0;
    return int.tryParse(ssid) ?? 0;
  }

  /// Check if this is an alias (WIDE1-1, etc.)
  bool get isAlias {
    final pattern = RegExp(r'^(WIDE|TRACE|RELAY)\d*$');
    return pattern.hasMatch(callsign);
  }

  /// Convert to TNC2 string format
  @override
  String toString() {
    return ssid.isEmpty ? callsign : '$callsign-$ssid';
  }

  /// Encode to AX.25 7-byte format
  ///
  /// Format: 6 bytes callsign (left-shifted), 1 byte SSID
  /// SSID byte format: 0x60 | (ssid << 1) | (isLast ? 0x01 : 0x00)
  Uint8List toAx25({bool isLast = false}) {
    final bytes = callsign.codeUnits;
    if (bytes.length > 6) {
      throw ArgumentError('Callsign $callsign is too long for AX.25 (max 6 chars)');
    }

    final ax25 = Uint8List(7);

    // Fill with shifted spaces (0x40 = ' ' << 1)
    for (int i = 0; i < 6; i++) {
      ax25[i] = 0x40;
    }

    // Encode callsign (shift left by 1)
    for (int i = 0; i < bytes.length; i++) {
      ax25[i] = bytes[i] << 1;
    }

    // SSID byte: 0x60 | (ssid << 1) | isLast
    ax25[6] = 0x60 | ((ssidValue << 1) & 0x1E) | (isLast ? 0x01 : 0x00);

    return ax25;
  }

  @override
  bool operator ==(Object other) =>
      other is Callsign && callsign == other.callsign && ssid == other.ssid;

  @override
  int get hashCode => callsign.hashCode ^ ssid.hashCode;
}

/// Digipeater in packet path
///
/// Extends Callsign with a "used" flag indicating whether
/// this digipeater has already repeated the packet.
class Digipeater extends Callsign {
  /// Whether this digipeater has repeated the packet (marked with *)
  final bool isUsed;

  /// Create from string format "CALL", "CALL-SSID", or "CALL*"
  Digipeater(String call)
      : isUsed = call.endsWith('*'),
        super(call.endsWith('*') ? call.substring(0, call.length - 1) : call);

  /// Create from raw AX.25 bytes
  Digipeater.fromBytes(Uint8List data, int offset)
      : isUsed = (data[offset + 6] & 0x80) != 0,
        super.fromBytes(data, offset);

  @override
  String toString() {
    return isUsed ? '${super.toString()}*' : super.toString();
  }

  @override
  Uint8List toAx25({bool isLast = false}) {
    final ax25 = super.toAx25(isLast: isLast);
    if (isUsed) {
      ax25[6] |= 0x80; // Set H-bit for "has been repeated"
    }
    return ax25;
  }

  /// Parse comma-separated digipeater path
  static List<Digipeater> parseList(String path) {
    if (path.isEmpty) return [];

    final parts = path.split(',');
    // Skip first element (destination)
    if (parts.length <= 1) return [];

    return parts.skip(1).map((s) => Digipeater(s.trim())).toList();
  }
}
