/// APRS Message Packet
///
/// Handles point-to-point messages, acknowledgments, and rejections
/// (APRS 1.0.1 chapter 14) including the reply-ack extension
/// (http://www.aprs.org/aprs11/replyacks.txt).
///
/// Formats:
///   :ADDRESSEE:message text           (no ack requested)
///   :ADDRESSEE:message text{MM        (ack requested, APRS 1.0.1)
///   :ADDRESSEE:message text{MM}       (ack requested, sender is reply-ack capable)
///   :ADDRESSEE:message text{MM}AA     (as above, plus a piggybacked ack for AA)
///   :ADDRESSEE:ackMM                  (ack, may also be ackMM}AA)
///   :ADDRESSEE:rejMM                  (reject)
class MessagePacket {
  /// Target callsign (addressee), upper case, without padding
  final String targetCallsign;

  /// Message body text ('ack' / 'rej' for acknowledgments / rejections)
  final String messageBody;

  /// Message number (1-5 chars). For a received ack/rej this is the number
  /// being acknowledged with any reply-ack suffix removed ("MM" of "MM}AA").
  /// For an outgoing ack/rej it is copied verbatim after 'ack'/'rej'.
  final String messageNumber;

  /// Reply-ack field. `null` means the plain APRS 1.0.1 "{MM" format.
  /// An empty string means "{MM}" (reply-ack capable, nothing to ack) and a
  /// non-empty value means "{MM}AA" (also acknowledges our message AA).
  final String? replyAck;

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
    this.replyAck,
    this.isAck = false,
    this.isRej = false,
    this.hasFault = false,
  });

  static final RegExp _ackRejPattern = RegExp(
    r'^(ack|rej)([A-Za-z0-9]{1,5})(\}[A-Za-z0-9]{0,5})?$',
    caseSensitive: false,
  );
  static final RegExp _msgIdPattern =
      RegExp(r'^([A-Za-z0-9]{1,5})(\}([A-Za-z0-9]{0,5}))?$');

  /// Parse from raw APRS message body bytes
  ///
  /// Format: :ADDRESSEE:message{msgno
  /// The leading ':' DTI should already be included
  factory MessagePacket.fromBytes(List<int> bodyBytes) {
    final message = String.fromCharCodes(bodyBytes);

    // The addressee field is fixed at 9 characters, followed by ':'.
    // Be lenient with senders that do not pad it.
    int sep = message.length > 10 && message[10] == ':' ? 10 : -1;
    if (sep < 0 && message.length > 1) sep = message.indexOf(':', 1);
    if (!message.startsWith(':') || sep < 2) {
      return MessagePacket(
        targetCallsign: '',
        messageBody: '',
        hasFault: true,
      );
    }

    final targetCallsign = message.substring(1, sep).trim().toUpperCase();
    // Trailing whitespace / CR / LF is not part of the text or the msg id
    final text = message.substring(sep + 1).trimRight();

    // Acknowledgment / rejection: the whole text is ackMM or rejMM
    // (optionally ackMM}AA from reply-ack capable stations).
    final ackMatch = _ackRejPattern.firstMatch(text);
    if (ackMatch != null) {
      final isAck = ackMatch.group(1)!.toLowerCase() == 'ack';
      return MessagePacket(
        targetCallsign: targetCallsign,
        messageBody: isAck ? 'ack' : 'rej',
        messageNumber: ackMatch.group(2)!,
        isAck: isAck,
        isRej: !isAck,
      );
    }

    // Message number after the last '{'
    final msgNumberIdx = text.lastIndexOf('{');
    if (msgNumberIdx > -1) {
      final idMatch = _msgIdPattern.firstMatch(text.substring(msgNumberIdx + 1));
      if (idMatch != null) {
        return MessagePacket(
          targetCallsign: targetCallsign,
          messageBody: text.substring(0, msgNumberIdx),
          messageNumber: idMatch.group(1)!,
          replyAck: idMatch.group(2) != null ? idMatch.group(3)! : null,
        );
      }
    }

    return MessagePacket(
      targetCallsign: targetCallsign,
      messageBody: text,
    );
  }

  /// Create a new message to send
  factory MessagePacket.create({
    required String targetCallsign,
    required String messageBody,
    String? messageNumber,
    String? replyAck,
  }) {
    return MessagePacket(
      targetCallsign: targetCallsign.toUpperCase(),
      messageBody: messageBody,
      messageNumber: messageNumber ?? '',
      replyAck: replyAck,
      isAck: messageBody.toLowerCase() == 'ack',
      isRej: messageBody.toLowerCase() == 'rej',
    );
  }

  /// Create an acknowledgment for a received message.
  ///
  /// [messageNumber] must be the message id exactly as received (for a
  /// reply-ack message "MM}AA" that is "MM}AA", see [rawMessageId]).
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

  /// The message id as it appeared after '{' ("MM", "MM}" or "MM}AA").
  /// This is what an ack/rej has to echo back.
  String get rawMessageId =>
      replyAck == null ? messageNumber : '$messageNumber}$replyAck';

  /// Whether the sender advertised reply-ack capability ("{MM}")
  bool get isReplyAckCapable => replyAck != null;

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
      return ':$paddedTarget:$messageBody{$rawMessageId';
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
