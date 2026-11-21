import 'dart:typed_data';
import 'callsign.dart';
import 'position.dart';
import 'message_packet.dart';

/// APRS packet types
enum AprsType {
  unspecified,
  position,
  positionWithTimestamp,
  message,
  status,
  object,
  item,
  weather,
  telemetry,
  query,
  thirdParty,
  userDefined,
}

/// Complete APRS packet
///
/// Represents a parsed APRS packet with all its components:
/// source, destination, digipeater path, and information field.
class AprsPacket {
  /// When the packet was received
  final DateTime receivedTimestamp;

  /// Original raw string (TNC2 format)
  final String? originalString;

  /// Source callsign
  final Callsign source;

  /// Destination callsign
  final Callsign destination;

  /// Digipeater path
  final List<Digipeater> digipeaters;

  /// Data Type Identifier (first char of info field)
  final String dti;

  /// Raw information field bytes
  final Uint8List payload;

  /// Parsed packet type
  final AprsType type;

  /// Position data (if present)
  final Position? position;

  /// Message data (if this is a message packet)
  final MessagePacket? message;

  /// Comment/status text
  final String? comment;

  /// Whether parsing encountered errors
  final bool hasFault;

  /// Error message if hasFault is true
  final String? faultReason;

  AprsPacket({
    DateTime? receivedTimestamp,
    this.originalString,
    required this.source,
    required this.destination,
    this.digipeaters = const [],
    required this.dti,
    required this.payload,
    this.type = AprsType.unspecified,
    this.position,
    this.message,
    this.comment,
    this.hasFault = false,
    this.faultReason,
  }) : receivedTimestamp = receivedTimestamp ?? DateTime.now();

  /// Get base callsign without SSID
  String get sourceBase => source.callsign;

  /// Get base destination without SSID
  String get destinationBase => destination.callsign;

  /// Get the I-gate callsign (after Q-construct)
  String? get igate {
    const qConstructs = {'qAR', 'qAS', 'qAC', 'qAO', 'qar', 'qas', 'qac', 'qao'};
    for (int i = 0; i < digipeaters.length - 1; i++) {
      if (qConstructs.contains(digipeaters[i].callsign)) {
        return digipeaters[i + 1].toString();
      }
    }
    return null;
  }

  /// Get the last used digipeater (marked with *)
  String? get lastUsedDigi {
    for (int i = digipeaters.length - 1; i >= 0; i--) {
      final d = digipeaters[i];
      if (d.isUsed && !d.isAlias) {
        return d.callsign;
      }
    }
    return null;
  }

  /// Get digipeater path as comma-separated string
  String get digiString {
    return digipeaters.map((d) => d.toString()).join(',');
  }

  /// Check if this is a position packet
  bool get hasPosition => position != null;

  /// Check if this is a message packet
  bool get hasMessage => message != null;

  /// Convert to TNC2 format string
  String toTnc2() {
    final buffer = StringBuffer();
    buffer.write(source.toString());
    buffer.write('>');
    buffer.write(destination.toString());

    if (digipeaters.isNotEmpty) {
      buffer.write(',');
      buffer.write(digiString);
    }

    buffer.write(':');
    buffer.write(String.fromCharCodes(payload));

    return buffer.toString();
  }

  /// Convert to AX.25 frame bytes (without FCS)
  Uint8List toAx25Frame() {
    final bytes = <int>[];

    // Destination address
    bytes.addAll(destination.toAx25());

    // Source address (mark as last if no digipeaters)
    bytes.addAll(source.toAx25(isLast: digipeaters.isEmpty));

    // Digipeaters
    for (int i = 0; i < digipeaters.length; i++) {
      final isLast = i == digipeaters.length - 1;
      bytes.addAll(digipeaters[i].toAx25(isLast: isLast));
    }

    // Control (UI frame) and PID (no layer 3)
    bytes.add(0x03);
    bytes.add(0xF0);

    // Information field
    bytes.addAll(payload);

    return Uint8List.fromList(bytes);
  }

  @override
  String toString() {
    final buffer = StringBuffer();
    buffer.writeln('-------------------------------');
    buffer.writeln('$source > $destination');
    if (digipeaters.isNotEmpty) {
      buffer.writeln('Via: $digiString');
    }
    buffer.writeln('Type: $type (DTI: $dti)');
    if (position != null) {
      buffer.writeln('Position: ${position!.toDecimalString()}');
    }
    if (message != null) {
      buffer.writeln('Message to ${message!.targetCallsign}: ${message!.messageBody}');
    }
    if (comment != null) {
      buffer.writeln('Comment: $comment');
    }
    return buffer.toString();
  }

  /// Create a copy with modified fields
  AprsPacket copyWith({
    DateTime? receivedTimestamp,
    String? originalString,
    Callsign? source,
    Callsign? destination,
    List<Digipeater>? digipeaters,
    String? dti,
    Uint8List? payload,
    AprsType? type,
    Position? position,
    MessagePacket? message,
    String? comment,
    bool? hasFault,
    String? faultReason,
  }) {
    return AprsPacket(
      receivedTimestamp: receivedTimestamp ?? this.receivedTimestamp,
      originalString: originalString ?? this.originalString,
      source: source ?? this.source,
      destination: destination ?? this.destination,
      digipeaters: digipeaters ?? this.digipeaters,
      dti: dti ?? this.dti,
      payload: payload ?? this.payload,
      type: type ?? this.type,
      position: position ?? this.position,
      message: message ?? this.message,
      comment: comment ?? this.comment,
      hasFault: hasFault ?? this.hasFault,
      faultReason: faultReason ?? this.faultReason,
    );
  }
}

/// Builder for creating APRS packets to transmit
class AprsPacketBuilder {
  String? _sourceCall;
  int _sourceSsid = 0;
  String? _destCall;
  int _destSsid = 0;
  final List<String> _digipeaters = [];
  Position? _position;
  String? _comment;
  String? _messageTarget;
  String? _messageBody;
  String? _messageNumber;
  String? _replyAck;

  /// Set source callsign
  AprsPacketBuilder source(String call, {int ssid = 0}) {
    _sourceCall = call.toUpperCase();
    _sourceSsid = ssid;
    return this;
  }

  /// Set destination callsign (default: APRS)
  AprsPacketBuilder destination(String call, {int ssid = 0}) {
    _destCall = call.toUpperCase();
    _destSsid = ssid;
    return this;
  }

  /// Add digipeater to path
  AprsPacketBuilder via(String digi) {
    _digipeaters.add(digi);
    return this;
  }

  /// Set standard WIDE1-1,WIDE2-1 path
  AprsPacketBuilder widePath() {
    _digipeaters.clear();
    _digipeaters.add('WIDE1-1');
    _digipeaters.add('WIDE2-1');
    return this;
  }

  /// Set position
  AprsPacketBuilder position(Position pos) {
    _position = pos;
    return this;
  }

  /// Set position from coordinates
  AprsPacketBuilder positionLatLon(
    double lat,
    double lon, {
    String symbolTable = '/',
    String symbolCode = '-',
  }) {
    _position = Position(
      latitude: lat,
      longitude: lon,
      symbolTable: symbolTable,
      symbolCode: symbolCode,
    );
    return this;
  }

  /// Set comment
  AprsPacketBuilder withComment(String comment) {
    _comment = comment;
    return this;
  }

  /// Set as message packet
  ///
  /// [replyAck]: null sends "{MM" (APRS 1.0.1), '' sends "{MM}" and 'AA'
  /// sends "{MM}AA" (reply-ack extension).
  AprsPacketBuilder message(
    String target,
    String body, {
    String? msgNumber,
    String? replyAck,
  }) {
    _messageTarget = target;
    _messageBody = body;
    _messageNumber = msgNumber;
    _replyAck = replyAck;
    return this;
  }

  /// Set path from a list of digipeater aliases (e.g. ['WIDE1-1', 'WIDE2-1'])
  AprsPacketBuilder path(List<String> digis) {
    _digipeaters
      ..clear()
      ..addAll(digis);
    return this;
  }

  /// Build position beacon packet
  AprsPacket buildPositionBeacon() {
    if (_sourceCall == null) throw StateError('Source callsign required');
    if (_position == null) throw StateError('Position required');

    final destCall = _destCall ?? 'APRS';

    // Build payload: =position[comment]
    // '=' (instead of '!') advertises that this station can receive messages
    final payload = StringBuffer();
    payload.write('='); // DTI for position without timestamp, messaging capable
    payload.write(_position!.toUncompressed());
    if (_comment != null) {
      payload.write(_comment);
    }

    return AprsPacket(
      source: Callsign.withSsid(_sourceCall!, _sourceSsid),
      destination: Callsign.withSsid(destCall, _destSsid),
      digipeaters: _digipeaters.map((d) => Digipeater(d)).toList(),
      dti: '=',
      payload: Uint8List.fromList(payload.toString().codeUnits),
      type: AprsType.position,
      position: _position,
      comment: _comment,
    );
  }

  /// Build message packet
  AprsPacket buildMessage() {
    if (_sourceCall == null) throw StateError('Source callsign required');
    if (_messageTarget == null) throw StateError('Message target required');
    if (_messageBody == null) throw StateError('Message body required');

    final destCall = _destCall ?? 'APRS';

    final msg = MessagePacket.create(
      targetCallsign: _messageTarget!,
      messageBody: _messageBody!,
      messageNumber: _messageNumber,
      replyAck: _replyAck,
    );

    return AprsPacket(
      source: Callsign.withSsid(_sourceCall!, _sourceSsid),
      destination: Callsign.withSsid(destCall, _destSsid),
      digipeaters: _digipeaters.map((d) => Digipeater(d)).toList(),
      dti: ':',
      payload: Uint8List.fromList(msg.toBytes()),
      type: AprsType.message,
      message: msg,
    );
  }
}
