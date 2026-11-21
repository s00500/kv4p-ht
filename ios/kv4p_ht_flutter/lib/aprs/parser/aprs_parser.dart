import 'dart:typed_data';
import 'callsign.dart';
import 'position.dart';
import 'message_packet.dart';
import 'aprs_packet.dart';

/// APRS packet parser
///
/// Parses TNC2-format strings and AX.25 frames into AprsPacket objects.
/// Supports position, message, status, and other APRS packet types.
class AprsParser {
  AprsParser._();

  /// Parse TNC2-format APRS string
  ///
  /// Format: SOURCE>DEST,VIA,VIA:payload
  static AprsPacket? parse(String packet) {
    try {
      // Find source>dest separator
      final gtIdx = packet.indexOf('>');
      if (gtIdx < 1) return null;

      final source = packet.substring(0, gtIdx).toUpperCase();

      // Find payload separator
      final colonIdx = packet.indexOf(':');
      if (colonIdx < gtIdx) return null;

      // Parse path (dest,via,via)
      final pathStr = packet.substring(gtIdx + 1, colonIdx);
      final pathParts = pathStr.split(',');
      if (pathParts.isEmpty) return null;

      final dest = pathParts[0].toUpperCase();
      final digis = pathParts.length > 1
          ? pathParts.skip(1).map((s) => Digipeater(s.trim())).toList()
          : <Digipeater>[];

      // Get payload
      final body = packet.substring(colonIdx + 1);
      if (body.isEmpty) return null;

      // Parse the body
      final result = _parseBody(source, dest, digis, body);
      return result.copyWith(originalString: packet);
    } catch (e) {
      return null;
    }
  }

  /// Parse raw AX.25 frame bytes
  ///
  /// The frame should NOT include FCS (CRC already validated)
  static AprsPacket? parseAx25(Uint8List frame) {
    try {
      if (frame.length < 16) return null; // Minimum: dest(7) + src(7) + ctrl(1) + pid(1)

      int pos = 0;

      // Destination (7 bytes)
      final dest = Callsign.fromBytes(frame, pos).toString();
      pos += 7;

      // Source (7 bytes)
      final source = Callsign.fromBytes(frame, pos).toString();
      pos += 7;

      // Digipeaters (while extension bit not set)
      final digis = <Digipeater>[];
      while ((frame[pos - 1] & 0x01) == 0 && pos + 7 <= frame.length) {
        digis.add(Digipeater.fromBytes(frame, pos));
        pos += 7;

        // Safety limit: max 8 digipeaters
        if (digis.length > 8) break;
      }

      // Control and PID
      if (pos + 2 > frame.length) return null;
      final control = frame[pos];
      final pid = frame[pos + 1];
      pos += 2;

      // Validate UI frame
      if (control != 0x03 || pid != 0xF0) {
        return AprsPacket(
          source: Callsign(source),
          destination: Callsign(dest),
          digipeaters: digis,
          dti: '?',
          payload: frame.sublist(pos),
          hasFault: true,
          faultReason: 'Not a UI frame (control=$control, pid=$pid)',
        );
      }

      // Get body
      if (pos >= frame.length) return null;
      final body = String.fromCharCodes(frame.sublist(pos));

      return _parseBody(source, dest, digis, body);
    } catch (e) {
      return null;
    }
  }

  /// Parse the information field (body) of an APRS packet
  static AprsPacket _parseBody(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
  ) {
    if (body.isEmpty) {
      return _fault(source, dest, digis, body, 'Empty body');
    }

    final dti = body[0];
    final payload = Uint8List.fromList(body.codeUnits);

    // Check for invalid DTIs
    if (_isInvalidDti(dti)) {
      return _fault(source, dest, digis, body, 'Invalid DTI: $dti');
    }

    try {
      switch (dti) {
        // Position with timestamp
        case '/':
        case '@':
          return _parsePositionWithTimestamp(source, dest, digis, body, payload);

        // Position without timestamp
        case '!':
        case '=':
          return _parsePosition(source, dest, digis, body, payload);

        // Mic-E position
        case '`':
        case '\'':
          return _parseMicE(source, dest, digis, body, payload);

        // NMEA data
        case '\$':
          if (body.startsWith('\$ULTW')) {
            // Ultimeter weather
            return _parseWeather(source, dest, digis, body, payload);
          }
          return _parseNmea(source, dest, digis, body, payload);

        // Message
        case ':':
          return _parseMessage(source, dest, digis, body, payload);

        // Object
        case ';':
          return _parseObject(source, dest, digis, body, payload);

        // Item
        case ')':
          return _parseItem(source, dest, digis, body, payload);

        // Status
        case '>':
          return _parseStatus(source, dest, digis, body, payload);

        // Query
        case '?':
          return _parseQuery(source, dest, digis, body, payload);

        // Weather (positionless)
        case '_':
        case '#':
        case '*':
          return _parseWeather(source, dest, digis, body, payload);

        // Telemetry
        case 'T':
          return _parseTelemetry(source, dest, digis, body, payload);

        // Third-party
        case '}':
          return _parseThirdParty(source, dest, digis, body, payload);

        // User-defined
        case '{':
          return _parseUserDefined(source, dest, digis, body, payload);

        default:
          return AprsPacket(
            source: Callsign(source),
            destination: Callsign(dest),
            digipeaters: digis,
            dti: dti,
            payload: payload,
            type: AprsType.unspecified,
          );
      }
    } catch (e) {
      return _fault(source, dest, digis, body, 'Parse error: $e');
    }
  }

  /// Compressed positions start with the symbol table id: '/', '\\',
  /// an overlay A-Z or a-j (APRS 1.0.1 chapter 9). Uncompressed ones start
  /// with a latitude digit.
  static bool _isCompressedSymbolTable(String c) {
    final code = c.codeUnitAt(0);
    return c == '/' ||
        c == '\\' ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x6A);
  }

  static bool _isInvalidDti(String dti) {
    final code = dti.codeUnitAt(0);
    // Invalid: A-S, U-Z, 0-9
    return (code >= 0x41 && code <= 0x53) ||
        (code >= 0x55 && code <= 0x5A) ||
        (code >= 0x30 && code <= 0x39);
  }

  static AprsPacket _fault(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    String reason,
  ) {
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: body.isNotEmpty ? body[0] : '?',
      payload: Uint8List.fromList(body.codeUnits),
      hasFault: true,
      faultReason: reason,
    );
  }

  /// Parse position without timestamp (! or =)
  static AprsPacket _parsePosition(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    final dti = body[0];
    Position? position;
    String? comment;

    if (body.length < 2) {
      return _fault(source, dest, digis, body, 'Position too short');
    }

    // Check if compressed (next char is symbol table)
    final isCompressed = _isCompressedSymbolTable(body[1]);

    if (isCompressed && body.length >= 14) {
      // Compressed: /YYYYXXXX$csT (13 chars after DTI)
      position = Position.fromCompressed(body, 1);
      if (body.length > 14) {
        comment = body.substring(14);
      }
    } else if (body.length >= 20) {
      // Uncompressed: ddmm.hhN/dddmm.hhW$ (19 chars after DTI)
      position = Position.fromUncompressed(body, 1);
      if (body.length > 20) {
        comment = body.substring(20);
      }
    }

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: dti,
      payload: payload,
      type: AprsType.position,
      position: position,
      comment: comment,
    );
  }

  /// Parse position with timestamp (/ or @)
  static AprsPacket _parsePositionWithTimestamp(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    final dti = body[0];

    // Timestamp is 7 chars after DTI (DDHHMMz, DDHHMM/ or HHMMSSh)
    if (body.length < 9) {
      return _fault(source, dest, digis, body, 'Timestamp too short');
    }

    // Skip DTI + timestamp, parse position
    final posBody = body.substring(8);
    Position? position;
    String? comment;

    if (posBody.isNotEmpty) {
      final isCompressed = _isCompressedSymbolTable(posBody[0]);

      if (isCompressed && posBody.length >= 13) {
        position = Position.fromCompressed(posBody, 0);
        if (posBody.length > 13) {
          comment = posBody.substring(13);
        }
      } else if (posBody.length >= 19) {
        position = Position.fromUncompressed(posBody, 0);
        if (posBody.length > 19) {
          comment = posBody.substring(19);
        }
      }
    }

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: dti,
      payload: payload,
      type: AprsType.positionWithTimestamp,
      position: position,
      comment: comment,
    );
  }

  /// Parse Mic-E encoded position
  static AprsPacket _parseMicE(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    final position = MicEPosition.decode(dest, body);
    String? comment;

    // Comment starts after position data
    if (body.length > 9) {
      comment = body.substring(9);
    }

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: body[0],
      payload: payload,
      type: AprsType.position,
      position: position,
      comment: comment,
    );
  }

  /// Parse APRS message
  static AprsPacket _parseMessage(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    final message = MessagePacket.fromBytes(body.codeUnits);

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: ':',
      payload: payload,
      type: AprsType.message,
      message: message,
      hasFault: message.hasFault,
    );
  }

  /// Parse status message
  static AprsPacket _parseStatus(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    final status = body.length > 1 ? body.substring(1) : '';

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: '>',
      payload: payload,
      type: AprsType.status,
      comment: status,
    );
  }

  /// Parse NMEA data
  static AprsPacket _parseNmea(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    // TODO: Parse NMEA sentences for position
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: '\$',
      payload: payload,
      type: AprsType.position,
      comment: body,
    );
  }

  /// Parse object
  static AprsPacket _parseObject(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    // Object format: ;name_____*DDHHMMzLAT/LONGsymbol
    if (body.length < 31) {
      return _fault(source, dest, digis, body, 'Object too short');
    }

    // TODO: Full object parsing
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: ';',
      payload: payload,
      type: AprsType.object,
      comment: body.substring(1),
    );
  }

  /// Parse item
  static AprsPacket _parseItem(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: ')',
      payload: payload,
      type: AprsType.item,
      comment: body.substring(1),
    );
  }

  /// Parse query
  static AprsPacket _parseQuery(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: '?',
      payload: payload,
      type: AprsType.query,
      comment: body.substring(1),
    );
  }

  /// Parse weather
  static AprsPacket _parseWeather(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    // TODO: Full weather parsing
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: body[0],
      payload: payload,
      type: AprsType.weather,
      comment: body.substring(1),
    );
  }

  /// Parse telemetry
  static AprsPacket _parseTelemetry(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: 'T',
      payload: payload,
      type: AprsType.telemetry,
      comment: body.substring(1),
    );
  }

  /// Parse third-party traffic
  static AprsPacket _parseThirdParty(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    // Third-party contains an embedded packet
    final embedded = body.substring(1);

    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: '}',
      payload: payload,
      type: AprsType.thirdParty,
      comment: embedded,
    );
  }

  /// Parse user-defined data
  static AprsPacket _parseUserDefined(
    String source,
    String dest,
    List<Digipeater> digis,
    String body,
    Uint8List payload,
  ) {
    return AprsPacket(
      source: Callsign(source),
      destination: Callsign(dest),
      digipeaters: digis,
      dti: '{',
      payload: payload,
      type: AprsType.userDefined,
      comment: body.substring(1),
    );
  }
}
