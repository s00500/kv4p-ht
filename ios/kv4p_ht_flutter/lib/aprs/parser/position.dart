import 'dart:math';

/// APRS Position with symbol information
///
/// Supports both uncompressed (human-readable) and compressed (Base91)
/// position formats as defined in the APRS specification.
class Position {
  /// Latitude in decimal degrees (-90 to 90)
  final double latitude;

  /// Longitude in decimal degrees (-180 to 180)
  final double longitude;

  /// Altitude in meters (-1 means unknown)
  final int altitude;

  /// Position ambiguity level (0 = full precision, 1-4 = decreasing precision)
  final int positionAmbiguity;

  /// APRS symbol table ('/' = primary, '\\' = alternate)
  final String symbolTable;

  /// APRS symbol code within the table
  final String symbolCode;

  Position({
    required this.latitude,
    required this.longitude,
    this.altitude = -1,
    this.positionAmbiguity = 0,
    this.symbolTable = '/',
    this.symbolCode = '-',
  });

  /// Create from uncompressed APRS position string
  ///
  /// Format: "ddmm.hhN/dddmm.hhW" (latitude/longitude in degrees-minutes)
  factory Position.fromUncompressed(String data, int offset) {
    // Latitude: ddmm.hhN (8 chars)
    final latStr = data.substring(offset, offset + 8);
    final lat = _parseLatitude(latStr);

    // Symbol table (1 char)
    final symTable = data.substring(offset + 8, offset + 9);

    // Longitude: dddmm.hhW (9 chars)
    final lonStr = data.substring(offset + 9, offset + 18);
    final lon = _parseLongitude(lonStr);

    // Symbol code (1 char)
    final symCode = data.substring(offset + 18, offset + 19);

    return Position(
      latitude: lat,
      longitude: lon,
      symbolTable: symTable,
      symbolCode: symCode,
    );
  }

  /// Create from compressed APRS position string
  ///
  /// Format: /YYYYXXXX$ (symbol, 4-char lat, 4-char lon, symbol, csT)
  factory Position.fromCompressed(String data, int offset) {
    final symTable = data[offset];
    final latChars = data.substring(offset + 1, offset + 5);
    final lonChars = data.substring(offset + 5, offset + 9);
    final symCode = data[offset + 9];

    // Decode Base91 latitude: lat = 90 - (y1-33)*91^3 + ... / 380926
    final lat = 90.0 - _decodeBase91(latChars) / 380926.0;

    // Decode Base91 longitude: lon = -180 + (x1-33)*91^3 + ... / 190463
    final lon = -180.0 + _decodeBase91(lonChars) / 190463.0;

    return Position(
      latitude: lat,
      longitude: lon,
      symbolTable: symTable,
      symbolCode: symCode,
    );
  }

  static double _parseLatitude(String str) {
    // Handle ambiguity (spaces in position)
    str = str.replaceAll(' ', '0');

    final degrees = double.tryParse(str.substring(0, 2)) ?? 0;
    final minutes = double.tryParse(str.substring(2, 7)) ?? 0;
    final direction = str[7];

    var lat = degrees + minutes / 60.0;
    if (direction == 'S') lat = -lat;

    return lat;
  }

  static double _parseLongitude(String str) {
    str = str.replaceAll(' ', '0');

    final degrees = double.tryParse(str.substring(0, 3)) ?? 0;
    final minutes = double.tryParse(str.substring(3, 8)) ?? 0;
    final direction = str[8];

    var lon = degrees + minutes / 60.0;
    if (direction == 'W') lon = -lon;

    return lon;
  }

  static int _decodeBase91(String chars) {
    int value = 0;
    for (int i = 0; i < 4; i++) {
      value = value * 91 + (chars.codeUnitAt(i) - 33);
    }
    return value;
  }

  /// Convert to uncompressed APRS format
  ///
  /// Returns 19 characters: "ddmm.hhN/dddmm.hhW$"
  String toUncompressed() {
    final latDms = _formatLatitude(latitude, positionAmbiguity);
    final lonDms = _formatLongitude(longitude, positionAmbiguity);
    return '$latDms$symbolTable$lonDms$symbolCode';
  }

  /// Convert to compressed APRS format
  ///
  /// Returns 13 characters: /YYYYXXXX$ sT
  String toCompressed({String csTField = ' sT'}) {
    // Latitude: 380926 * (90 - lat)
    final latBase = (380926 * (90 - latitude)).round();
    final latChars = _encodeBase91(latBase);

    // Longitude: 190463 * (180 + lon)
    final lonBase = (190463 * (180 + longitude)).round();
    final lonChars = _encodeBase91(lonBase);

    return '$symbolTable$latChars$lonChars$symbolCode$csTField';
  }

  String _encodeBase91(int value) {
    final chars = <int>[];
    var remaining = value;

    for (int i = 0; i < 4; i++) {
      final divisor = pow(91, 3 - i).toInt();
      final digit = remaining ~/ divisor + 33;
      chars.add(digit);
      remaining %= divisor;
    }

    return String.fromCharCodes(chars);
  }

  String _formatLatitude(double lat, int ambiguity) {
    final negative = lat < 0;
    lat = lat.abs();

    final minFrac = (lat * 6000).round();
    final deg = minFrac ~/ 6000;
    final min = (minFrac ~/ 100) % 60;
    final frac = minFrac % 100;

    final String ambiguousFrac;
    // APRS 1.0.1 ch. 8: level 1 blanks the last digit (1/10 minute),
    // level 4 blanks all minute digits (1 degree)
    switch (ambiguity) {
      case 1:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.${frac ~/ 10} ';
        break;
      case 2:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.  ';
        break;
      case 3:
        ambiguousFrac = '${min ~/ 10} .  ';
        break;
      case 4:
        ambiguousFrac = '  .  ';
        break;
      default:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.${frac.toString().padLeft(2, '0')}';
    }

    final dir = negative ? 'S' : 'N';
    return '${deg.toString().padLeft(2, '0')}$ambiguousFrac$dir';
  }

  String _formatLongitude(double lon, int ambiguity) {
    final negative = lon < 0;
    lon = lon.abs();

    final minFrac = (lon * 6000).round();
    final deg = minFrac ~/ 6000;
    final min = (minFrac ~/ 100) % 60;
    final frac = minFrac % 100;

    final String ambiguousFrac;
    // APRS 1.0.1 ch. 8: level 1 blanks the last digit (1/10 minute),
    // level 4 blanks all minute digits (1 degree)
    switch (ambiguity) {
      case 1:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.${frac ~/ 10} ';
        break;
      case 2:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.  ';
        break;
      case 3:
        ambiguousFrac = '${min ~/ 10} .  ';
        break;
      case 4:
        ambiguousFrac = '  .  ';
        break;
      default:
        ambiguousFrac = '${min.toString().padLeft(2, '0')}.${frac.toString().padLeft(2, '0')}';
    }

    final dir = negative ? 'W' : 'E';
    return '${deg.toString().padLeft(3, '0')}$ambiguousFrac$dir';
  }

  /// Calculate distance to another position in miles
  double distanceTo(Position other) {
    const earthRadius = 3958.75; // miles

    final dLat = _toRadians(other.latitude - latitude);
    final dLon = _toRadians(other.longitude - longitude);

    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_toRadians(latitude)) *
            cos(_toRadians(other.latitude)) *
            sin(dLon / 2) *
            sin(dLon / 2);

    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadius * c;
  }

  /// Calculate bearing to another position in degrees (0-360)
  double bearingTo(Position other) {
    final lat1 = _toRadians(latitude);
    final lat2 = _toRadians(other.latitude);
    final dLon = _toRadians(other.longitude - longitude);

    final y = sin(dLon) * cos(lat2);
    final x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon);

    return (_toDegrees(atan2(y, x)) + 360) % 360;
  }

  static double _toRadians(double degrees) => degrees * pi / 180;
  static double _toDegrees(double radians) => radians * 180 / pi;

  @override
  String toString() {
    return 'Position(${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)})';
  }

  /// Format as human-readable decimal string
  String toDecimalString() {
    return '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
  }
}

/// Mic-E position decoder
///
/// Mic-E encodes position in the destination address and uses
/// a compact body format for moving stations.
class MicEPosition {
  /// Decode Mic-E position from destination and body
  ///
  /// The destination address encodes latitude digits and message type.
  /// The body encodes longitude, speed, and course.
  static Position? decode(String destination, String body) {
    if (destination.length < 6 || body.length < 8) return null;

    try {
      // Extract latitude from destination
      final lat = _decodeLatitude(destination);

      // Extract longitude from body (positions 1-3)
      final lon = _decodeLongitude(body, destination);

      // Symbol (positions 7-8 in body)
      final symCode = body.length > 7 ? body[7] : '-';
      final symTable = body.length > 8 ? body[8] : '/';

      return Position(
        latitude: lat,
        longitude: lon,
        symbolTable: symTable,
        symbolCode: symCode,
      );
    } catch (e) {
      return null;
    }
  }

  static double _decodeLatitude(String dest) {
    double lat = 0;

    for (int i = 0; i < 6; i++) {
      final c = dest.codeUnitAt(i);
      int digit;

      if (c >= 0x30 && c <= 0x39) {
        digit = c - 0x30;
      } else if (c >= 0x41 && c <= 0x4A) {
        digit = c - 0x41;
      } else if (c >= 0x50 && c <= 0x59) {
        digit = c - 0x50;
      } else if (c == 0x4B || c == 0x4C || c == 0x5A) {
        digit = 0; // Space/ambiguity
      } else {
        digit = 0;
      }

      switch (i) {
        case 0:
          lat = digit * 10;
          break;
        case 1:
          lat += digit;
          break;
        case 2:
          lat += digit * 10 / 60;
          break;
        case 3:
          lat += digit / 60;
          break;
        case 4:
          lat += digit / 600;
          break;
        case 5:
          lat += digit / 6000;
          break;
      }
    }

    // North/South from dest[3]
    final c3 = dest.codeUnitAt(3);
    if (c3 >= 0x30 && c3 <= 0x4C) {
      lat = -lat; // South
    }

    return lat;
  }

  static double _decodeLongitude(String body, String dest) {
    // Longitude degrees from body[1]
    var d = body.codeUnitAt(1) - 28;
    final c4 = dest.codeUnitAt(4);
    if (c4 >= 0x50) d += 100;
    if (d >= 180 && d <= 189) d -= 80;
    if (d >= 190 && d <= 199) d -= 190;

    // Longitude minutes from body[2]
    var m = body.codeUnitAt(2) - 28;
    if (m >= 60) m -= 60;

    // Longitude hundredths from body[3]
    final h = body.codeUnitAt(3) - 28;

    var lon = d + m / 60.0 + h / 6000.0;

    // East/West from dest[5]
    final c5 = dest.codeUnitAt(5);
    if (c5 >= 0x50) {
      lon = -lon; // West
    }

    return lon;
  }
}
