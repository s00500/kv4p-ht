import 'dart:async';
import 'package:flutter/foundation.dart';
import '../parser/aprs_packet.dart';
import '../parser/message_packet.dart';
import 'aprs_service.dart';

/// Delivery state of an APRS message
enum AprsMessageStatus {
  /// Incoming message
  received,

  /// Outgoing, sent without requesting an ack (e.g. bulletins)
  sent,

  /// Outgoing, waiting for an ack (retries running)
  pending,

  /// Outgoing, acknowledged by the recipient
  acked,

  /// Outgoing, rejected by the recipient
  rejected,

  /// Outgoing, no ack after all retries (or TX error)
  failed,
}

/// A message in the APRS conversation log
class AprsMessage {
  /// Local unique id
  final int id;

  /// The other station (sender for incoming, addressee for outgoing)
  final String peer;

  /// Addressee as it appeared on air (incoming: my call with or without SSID)
  final String addressee;

  final String text;
  final bool isOutgoing;

  /// APRS message number ("" if no ack requested)
  final String messageNumber;

  final DateTime timestamp;

  AprsMessageStatus status;

  /// Number of times an outgoing message has been transmitted
  int transmitCount = 0;
  DateTime? lastTransmit;
  String? lastError;
  bool _inFlight = false;

  AprsMessage({
    required this.id,
    required this.peer,
    required this.addressee,
    required this.text,
    required this.isOutgoing,
    required this.messageNumber,
    required this.timestamp,
    required this.status,
  });

  @override
  String toString() =>
      '${isOutgoing ? '>' : '<'} $peer #$messageNumber "$text" ${status.name}';
}

/// APRS messaging: numbering, retries, acks, duplicate suppression.
///
/// Implements APRS 1.0.1 chapter 14 messages/acks/rejs and the reply-ack
/// extension (http://www.aprs.org/aprs11/replyacks.txt):
/// - outgoing messages get a 2 character message number and are retried
///   until acked/rejected or [retryIntervals] are exhausted
/// - incoming messages addressed to my full callsign or to my base callsign
///   (without SSID) are shown; those addressed exactly to my full callsign
///   and carrying a message number are acked (the ack echoes the id as
///   received, e.g. "ackMM}AA")
/// - repeated copies (digipeated or retried) are shown only once but acked
///   again unless an ack was sent within [ackHoldoff]
/// - a reply-ack "{MM}AA" acks our message AA; stations that send "{MM}"
///   get our messages in reply-ack format with their last message id
///   piggybacked
class AprsMessageService {
  /// Wait after the n-th transmission before the next one. The message
  /// fails if no ack arrives within the last interval.
  static const List<Duration> defaultRetryIntervals = [
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 120),
    Duration(seconds: 240),
    Duration(seconds: 240),
  ];

  /// Max message length per APRS 1.0.1
  static const int maxTextLength = 67;

  final Future<void> Function(MessagePacket packet) _transmit;
  final String? Function() _myCallsign;
  final DateTime Function() _clock;
  final void Function(int sequence)? _onSequenceChanged;

  final List<Duration> retryIntervals;

  /// Incoming copies of the same message within this window are duplicates
  final Duration duplicateWindow;

  /// Don't re-ack the same message more often than this
  final Duration ackHoldoff;

  /// Automatically ack numbered messages addressed to my full callsign
  bool autoAck;

  static const int maxMessages = 500;

  int _sequence;
  int _nextLocalId = 1;
  final List<AprsMessage> _messages = [];
  final Map<String, DateTime> _seenIncoming = {};
  final Map<String, DateTime> _lastAckSent = {};

  /// Stations that advertised reply-ack capability -> their last message id
  final Map<String, String> _replyAckPeers = {};

  final _controller = StreamController<List<AprsMessage>>.broadcast();
  final _incomingController = StreamController<AprsMessage>.broadcast();
  StreamSubscription<AprsPacket>? _packetSubscription;
  Timer? _retryTimer;

  AprsMessageService({
    required Future<void> Function(MessagePacket packet) transmit,
    required String? Function() myCallsign,
    int initialSequence = 0,
    void Function(int sequence)? onSequenceChanged,
    DateTime Function()? clock,
    this.retryIntervals = defaultRetryIntervals,
    this.duplicateWindow = const Duration(minutes: 30),
    this.ackHoldoff = const Duration(seconds: 15),
    this.autoAck = true,
  })  : _transmit = transmit,
        _myCallsign = myCallsign,
        _sequence = initialSequence,
        _onSequenceChanged = onSequenceChanged,
        _clock = clock ?? DateTime.now;

  /// Create a message service wired to an [AprsService]: listens to its
  /// received packets, transmits through it and runs the retry timer.
  factory AprsMessageService.forAprsService(
    AprsService aprsService, {
    int initialSequence = 0,
    void Function(int sequence)? onSequenceChanged,
  }) {
    final service = AprsMessageService(
      transmit: aprsService.sendMessagePacket,
      myCallsign: () => aprsService.myFullCallsign,
      initialSequence: initialSequence,
      onSequenceChanged: onSequenceChanged,
    );
    service._packetSubscription =
        aprsService.packetStream.listen(service.handlePacket);
    service._retryTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => service.processRetries(),
    );
    return service;
  }

  /// All messages, oldest first
  List<AprsMessage> get messages => List.unmodifiable(_messages);

  /// Emits the full message list whenever something changes
  Stream<List<AprsMessage>> get messagesStream => _controller.stream;

  /// Emits each new (non-duplicate) incoming message
  Stream<AprsMessage> get incomingStream => _incomingController.stream;

  /// Current message number sequence (persist this across app restarts)
  int get sequence => _sequence;

  /// Restore the persisted sequence, unless numbers were already allocated
  void restoreSequence(int value) {
    if (_sequence == 0) _sequence = value;
  }

  // ============ Outgoing ============

  /// Group addressees (bulletins, announcements, CQ) are never acked, so
  /// messages to them are sent once without a message number.
  static bool isGroupAddressee(String addressee) {
    final a = addressee.toUpperCase();
    return a.startsWith('BLN') ||
        a.startsWith('NWS') ||
        const {'CQ', 'QST', 'ALL'}.contains(a);
  }

  /// Send a message to [to]. If [requestAck] is null, an ack is requested
  /// unless the addressee is a group (see [isGroupAddressee]).
  Future<AprsMessage> send(String to, String text, {bool? requestAck}) async {
    final addressee = to.trim().toUpperCase();
    if (addressee.isEmpty || addressee.length > 9) {
      throw ArgumentError('Addressee must be 1-9 characters');
    }
    if (text.isEmpty || text.length > maxTextLength) {
      throw ArgumentError('Message must be 1-$maxTextLength characters');
    }
    if (text.contains(RegExp(r'[{|~]'))) {
      throw ArgumentError('Message must not contain {, | or ~');
    }

    final wantAck = requestAck ?? !isGroupAddressee(addressee);

    final message = AprsMessage(
      id: _nextLocalId++,
      peer: addressee,
      addressee: addressee,
      text: text,
      isOutgoing: true,
      messageNumber: wantAck ? _nextMessageNumber() : '',
      timestamp: _clock(),
      status: wantAck ? AprsMessageStatus.pending : AprsMessageStatus.sent,
    );
    _add(message);

    await _transmitOutgoing(message);
    return message;
  }

  /// Manually retransmit a message (e.g. after it failed). Restarts retries.
  Future<void> resend(AprsMessage message) async {
    if (!message.isOutgoing) return;
    if (message.messageNumber.isNotEmpty) {
      message.status = AprsMessageStatus.pending;
      message.transmitCount = 0;
    }
    _emit();
    await _transmitOutgoing(message);
  }

  /// Retransmit pending messages whose retry interval has elapsed and fail
  /// those that ran out of retries. Called periodically.
  void processRetries() {
    final now = _clock();
    for (final message in _messages) {
      if (!message.isOutgoing ||
          message.status != AprsMessageStatus.pending ||
          message._inFlight ||
          message.lastTransmit == null ||
          message.transmitCount == 0) {
        continue;
      }
      final index = message.transmitCount - 1;
      final wait = retryIntervals[index.clamp(0, retryIntervals.length - 1)];
      if (now.difference(message.lastTransmit!) < wait) continue;

      if (message.transmitCount >= retryIntervals.length) {
        message.status = AprsMessageStatus.failed;
        message.lastError ??= 'No ack received';
        _emit();
      } else {
        unawaited(_transmitOutgoing(message));
      }
    }
  }

  Future<void> _transmitOutgoing(AprsMessage message) async {
    if (message._inFlight) return;
    message._inFlight = true;

    // Reply-ack: piggyback the last message id we received from this
    // station. Computed at transmission time so retries carry the latest.
    final String? replyAck =
        message.messageNumber.isNotEmpty ? _replyAckPeers[message.peer] : null;

    final packet = MessagePacket.create(
      targetCallsign: message.peer,
      messageBody: message.text,
      messageNumber: message.messageNumber.isEmpty ? null : message.messageNumber,
      replyAck: replyAck,
    );

    try {
      await _transmit(packet);
      message.transmitCount++;
      message.lastTransmit = _clock();
      message.lastError = null;
    } catch (e) {
      message.lastError = e.toString();
      if (message.transmitCount == 0) {
        message.status = AprsMessageStatus.failed;
      } else {
        // Try again at the next retry slot
        message.lastTransmit = _clock();
      }
      debugPrint('[AprsMessageService] TX failed: $e');
    } finally {
      message._inFlight = false;
      _emit();
    }
  }

  /// Two character message id (0-9, A-Z), as required by reply-ack.
  /// Skips "00"; wraps after ZZ.
  String _nextMessageNumber() {
    _sequence = _sequence % (36 * 36 - 1) + 1;
    _onSequenceChanged?.call(_sequence);
    const digits = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    return digits[_sequence ~/ 36] + digits[_sequence % 36];
  }

  // ============ Incoming ============

  /// Process a received packet. Non-message packets are ignored.
  void handlePacket(AprsPacket packet) {
    final msg = packet.message;
    if (msg == null || packet.type != AprsType.message || packet.hasFault) {
      return;
    }

    final me = _myCallsign()?.toUpperCase();
    if (me == null || me.isEmpty) return;

    final from = packet.source.toString().toUpperCase();
    // Our own transmission heard back through a digipeater
    if (from == me) return;

    final addressee = msg.targetCallsign.toUpperCase();
    final exactMatch = addressee == me;
    final baseMatch = addressee == _baseCall(me);
    if (!exactMatch && !baseMatch) return;

    if (msg.isAck || msg.isRej) {
      _handleAck(from, msg.messageNumber, rejected: msg.isRej);
      return;
    }

    // Reply-ack: "{MM}AA" acks our message AA; "{MM}" alone advertises
    // capability. Remember MM to piggyback it on our next message.
    if (msg.isReplyAckCapable && msg.messageNumber.isNotEmpty) {
      _replyAckPeers[from] = msg.messageNumber;
      if (msg.replyAck!.isNotEmpty) {
        _handleAck(from, msg.replyAck!, rejected: false);
      }
    }

    if (msg.needsAck && exactMatch && autoAck) {
      _sendAck(from, msg);
    }

    // Duplicate suppression: same sender + message number (or same text for
    // unnumbered messages) within the window is shown only once. The
    // reply-ack part is not part of the key since it can change on retries.
    final now = _clock();
    _seenIncoming.removeWhere((_, t) => now.difference(t) > duplicateWindow);
    final key = msg.messageNumber.isNotEmpty
        ? '$from#${msg.messageNumber}'
        : '$from:${msg.messageBody}';
    if (_seenIncoming.containsKey(key)) return;
    _seenIncoming[key] = now;

    final message = AprsMessage(
      id: _nextLocalId++,
      peer: from,
      addressee: addressee,
      text: msg.messageBody,
      isOutgoing: false,
      messageNumber: msg.messageNumber,
      timestamp: packet.receivedTimestamp,
      status: AprsMessageStatus.received,
    );
    _add(message);
    _incomingController.add(message);
  }

  void _handleAck(String from, String messageNumber, {required bool rejected}) {
    var changed = false;
    for (final message in _messages) {
      if (message.isOutgoing &&
          message.peer == from &&
          message.messageNumber == messageNumber &&
          (message.status == AprsMessageStatus.pending ||
              message.status == AprsMessageStatus.failed)) {
        message.status =
            rejected ? AprsMessageStatus.rejected : AprsMessageStatus.acked;
        changed = true;
      }
    }
    if (changed) _emit();
  }

  void _sendAck(String to, MessagePacket msg) {
    final now = _clock();
    final key = '$to#${msg.messageNumber}';
    final last = _lastAckSent[key];
    if (last != null && now.difference(last) < ackHoldoff) return;
    _lastAckSent[key] = now;
    _lastAckSent.removeWhere((_, t) => now.difference(t) > duplicateWindow);

    // The ack echoes the message id exactly as received ("ackMM}AA")
    final ack = MessagePacket.ack(
      targetCallsign: to,
      messageNumber: msg.rawMessageId,
    );
    _transmit(ack).catchError((Object e) {
      debugPrint('[AprsMessageService] Ack TX failed: $e');
    });
  }

  static String _baseCall(String call) {
    final dash = call.indexOf('-');
    return dash < 0 ? call : call.substring(0, dash);
  }

  // ============ Helpers ============

  void _add(AprsMessage message) {
    _messages.add(message);
    while (_messages.length > maxMessages) {
      _messages.removeAt(0);
    }
    _emit();
  }

  void _emit() {
    if (!_controller.isClosed) _controller.add(messages);
  }

  /// Remove all messages from the log
  void clear() {
    _messages.clear();
    _emit();
  }

  void dispose() {
    _retryTimer?.cancel();
    _packetSubscription?.cancel();
    _controller.close();
    _incomingController.close();
  }
}
