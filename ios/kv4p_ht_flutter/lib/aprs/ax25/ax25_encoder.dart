import 'dart:typed_data';
import 'ax25_packet.dart';

/// Utility class for encoding AX.25 frames for transmission
class Ax25Encoder {
  Ax25Encoder._();

  /// Default APRS destination callsign
  static const String aprsDestination = 'APRS';

  /// Default control byte for UI frame
  static const int controlUI = 0x03;

  /// Default PID for no Layer 3
  static const int pidNoL3 = 0xF0;

  /// Build an APRS packet from components
  static Ax25Packet buildAprsPacket({
    required String source,
    String destination = aprsDestination,
    List<String> path = const [],
    required String payload,
  }) {
    return Ax25Packet(
      destination: destination,
      source: source,
      path: path,
      control: controlUI,
      pid: pidNoL3,
      payload: Uint8List.fromList(payload.codeUnits),
    );
  }

  /// Build an APRS position beacon
  static Ax25Packet buildPositionBeacon({
    required String source,
    required double latitude,
    required double longitude,
    String symbol = '/',
    String symbolTable = '/',
    String comment = '',
    List<String> path = const ['WIDE1-1', 'WIDE2-1'],
  }) {
    // Build position string (uncompressed format)
    final latStr = _formatLatitude(latitude);
    final lonStr = _formatLongitude(longitude);
    final payload = '=$latStr$symbolTable$lonStr$symbol$comment';

    return buildAprsPacket(
      source: source,
      path: path,
      payload: payload,
    );
  }

  /// Build an APRS message packet
  static Ax25Packet buildMessage({
    required String source,
    required String addressee,
    required String message,
    String? messageNumber,
    List<String> path = const ['WIDE1-1', 'WIDE2-1'],
  }) {
    // Pad addressee to 9 characters
    final paddedAddressee = addressee.padRight(9);
    String payload = ':$paddedAddressee:$message';
    if (messageNumber != null) {
      payload += '{$messageNumber';
    }

    return buildAprsPacket(
      source: source,
      path: path,
      payload: payload,
    );
  }

  /// Build an APRS acknowledgement
  static Ax25Packet buildAck({
    required String source,
    required String addressee,
    required String messageNumber,
    List<String> path = const ['WIDE1-1', 'WIDE2-1'],
  }) {
    final paddedAddressee = addressee.padRight(9);
    final payload = ':$paddedAddressee:ack$messageNumber';

    return buildAprsPacket(
      source: source,
      path: path,
      payload: payload,
    );
  }

  /// Format latitude for APRS (uncompressed)
  /// Format: DDMM.mmN or DDMM.mmS
  static String _formatLatitude(double lat) {
    final ns = lat >= 0 ? 'N' : 'S';
    lat = lat.abs();
    final degrees = lat.floor();
    final minutes = (lat - degrees) * 60;
    return '${degrees.toString().padLeft(2, '0')}${minutes.toStringAsFixed(2).padLeft(5, '0')}$ns';
  }

  /// Format longitude for APRS (uncompressed)
  /// Format: DDDMM.mmE or DDDMM.mmW
  static String _formatLongitude(double lon) {
    final ew = lon >= 0 ? 'E' : 'W';
    lon = lon.abs();
    final degrees = lon.floor();
    final minutes = (lon - degrees) * 60;
    return '${degrees.toString().padLeft(3, '0')}${minutes.toStringAsFixed(2).padLeft(5, '0')}$ew';
  }
}
