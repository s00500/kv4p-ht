/// APRS Message Packet
///
/// Handles point-to-point messages, acknowledgments, and rejections.
/// Format: :ADDRESSEE:message{msgno
class MessagePacket {
  /// Target callsign (addressee)
  final String targetCallsign;

  /// Message body text
  final String messageBody;

  /// Message number for ack/rej (1-5 chars)
  final String messageNumber;

  /// Whether this is an acknowledgment
  final bool isAck;

  /// Whether this is a rejection
  final bool isRej;

  /// Whether parsing encountered an error
  final bool hasFault;

  MessagePacket({
    required this.targetCallsign,
    required this.messageBody,
    this.messageNumber = '',
    this.isAck = false,
    this.isRej = false,
    this.hasFault = false,
  });

  /// Parse from raw APRS message body bytes
  ///
  /// Format: :ADDRESSEE:message{msgno
  /// The leading ':' DTI should already be included
  factory MessagePacket.fromBytes(List<int> bodyBytes) {
    final message = String.fromCharCodes(bodyBytes);

    if (message.length < 2) {
      return MessagePacket(
        targetCallsign: '',
        messageBody: '',
        hasFault: true,
      );
    }

    // Find the second colon (after addressee)
    final msgSpc = message.indexOf(':', 2);
    String targetCallsign;

    if (msgSpc < 1) {
      targetCallsign = 'UNKNOWN';
    } else {
      // Addressee is 9 chars, padded with spaces
      targetCallsign = message.substring(1, msgSpc).trim().toUpperCase();
    }

    // Find message number (after '{')
    final msgNumberIdx = message.lastIndexOf('{');
    String messageNumber = '';
    String messageBody;

    if (msgNumberIdx > -1) {
      messageNumber = message.substring(msgNumberIdx + 1);
      messageBody = message.substring(11, msgNumberIdx);
    } else {
      messageBody = message.length > 11 ? message.substring(11) : '';
    }

    // Check for ack/rej
    final lcMsg = messageBody.toLowerCase();
    bool isAck = false;
    bool isRej = false;

    if (lcMsg.startsWith('ack')) {
      isAck = true;
      messageNumber = messageBody.substring(3);
      messageBody = 'ack';
    } else if (lcMsg.startsWith('rej')) {
      isRej = true;
      messageNumber = messageBody.substring(3);
      messageBody = 'rej';
    }

    return MessagePacket(
      targetCallsign: targetCallsign,
      messageBody: messageBody,
      messageNumber: messageNumber,
      isAck: isAck,
      isRej: isRej,
    );
  }

  /// Create a new message to send
  factory MessagePacket.create({
    required String targetCallsign,
    required String messageBody,
    String? messageNumber,
  }) {
    return MessagePacket(
      targetCallsign: targetCallsign.toUpperCase(),
      messageBody: messageBody,
      messageNumber: messageNumber ?? '',
      isAck: messageBody.toLowerCase() == 'ack',
      isRej: messageBody.toLowerCase() == 'rej',
    );
  }

  /// Create an acknowledgment for a received message
  factory MessagePacket.ack({
    required String targetCallsign,
    required String messageNumber,
  }) {
    return MessagePacket(
      targetCallsign: targetCallsign.toUpperCase(),
      messageBody: 'ack',
      messageNumber: messageNumber,
      isAck: true,
    );
  }

  /// Create a rejection for a received message
  factory MessagePacket.reject({
    required String targetCallsign,
    required String messageNumber,
  }) {
    return MessagePacket(
      targetCallsign: targetCallsign.toUpperCase(),
      messageBody: 'rej',
      messageNumber: messageNumber,
      isRej: true,
    );
  }

  /// Convert to APRS message format string
  ///
  /// Format: :ADDRESSEE:message{msgno
  @override
  String toString() {
    // Addressee must be exactly 9 characters, padded with spaces
    final paddedTarget = targetCallsign.padRight(9);

    if (isAck || isRej) {
      return ':$paddedTarget:$messageBody$messageNumber';
    } else if (messageNumber.isNotEmpty) {
      return ':$paddedTarget:$messageBody{$messageNumber';
    } else {
      return ':$paddedTarget:$messageBody';
    }
  }

  /// Get the raw bytes for this message
  List<int> toBytes() {
    return toString().codeUnits;
  }

  /// Check if this message requires an acknowledgment
  bool get needsAck => messageNumber.isNotEmpty && !isAck && !isRej;

  /// Check if this is a bulletin (addressed to "BLN*")
  bool get isBulletin => targetCallsign.startsWith('BLN');

  /// Check if this is an announcement (addressed to "NWS*" etc.)
  bool get isAnnouncement =>
      targetCallsign.startsWith('NWS') || targetCallsign.startsWith('SKY');
}

/// APRS Status message
///
/// Format: >status text
class StatusPacket {
  /// Status text
  final String status;

  /// Optional Maidenhead grid square (4 or 6 chars)
  final String? gridSquare;

  /// Optional timestamp
  final DateTime? timestamp;

  StatusPacket({
    required this.status,
    this.gridSquare,
    this.timestamp,
  });

  /// Parse from raw status body (after '>' DTI)
  factory StatusPacket.fromString(String body) {
    String status = body;
    String? grid;
    DateTime? ts;

    // Check for Maidenhead grid at start
    if (body.length >= 4) {
      final gridPattern = RegExp(r'^[A-R]{2}[0-9]{2}([A-X]{2})?');
      final match = gridPattern.firstMatch(body);
      if (match != null) {
        grid = match.group(0);
        status = body.substring(grid!.length).trim();
      }
    }

    // Check for timestamp (zulu format)
    if (body.length >= 7 && body[6] == 'z') {
      // DHMz format
      // TODO: Parse timestamp
    }

    return StatusPacket(
      status: status,
      gridSquare: grid,
      timestamp: ts,
    );
  }

  @override
  String toString() {
    if (gridSquare != null) {
      return '>$gridSquare $status';
    }
    return '>$status';
  }
}
