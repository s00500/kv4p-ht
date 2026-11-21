import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';
import '../afsk/afsk_multi_demodulator.dart';
import '../ax25/ax25_packet.dart';
import '../parser/aprs_packet.dart';
import '../parser/aprs_parser.dart';
import '../parser/callsign.dart';
import '../parser/message_packet.dart';
import '../parser/position.dart';

/// APRS Service - Main coordinator for APRS TX/RX
///
/// Integrates with AudioService for decoded PCM and RadioService for PTT control.
/// Provides real-time APRS packet reception and transmission.
class AprsService {
  final AudioService _audioService;
  final RadioService _radioService;

  // Configuration
  String? _myCallsign;
  int _mySsid = 0;
  List<String> _digipeaters = ['WIDE1-1', 'WIDE2-1'];
  Position? _myPosition;
  String _comment = '';
  String _destination = 'APRS';

  // Demodulator
  DualAfskDemodulator? _demodulator;
  StreamSubscription<Int16List>? _pcmSubscription;

  // TX state. Transmissions are queued and sent one after another, so an
  // auto-ack or a message retry never collides with a beacon in progress.
  bool _isTransmitting = false;
  Future<void> _txQueue = Future.value();

  // Recent packets, kept so a UI that is opened later can show them
  static const int maxRecentPackets = 100;
  final List<AprsPacket> _recentPackets = [];

  // Packet streams
  final _packetController = StreamController<AprsPacket>.broadcast();
  final _rawPacketController = StreamController<Uint8List>.broadcast();
  final _txStateController = StreamController<bool>.broadcast();

  // Statistics
  int _packetsReceived = 0;
  int _packetsDecoded = 0;
  int _packetErrors = 0;

  AprsService({
    required AudioService audioService,
    required RadioService radioService,
  })  : _audioService = audioService,
        _radioService = radioService;

  // ============ Configuration ============

  /// Set my callsign for TX
  void setCallsign(String callsign, {int ssid = 0}) {
    _myCallsign = callsign.trim().toUpperCase();
    _mySsid = ssid;
  }

  /// Set digipeater path (e.g., ['WIDE1-1', 'WIDE2-1'])
  void setDigipeaters(List<String> digis) {
    _digipeaters = List.of(digis);
  }

  /// Set my position for beacons
  void setPosition(Position position) {
    _myPosition = position;
  }

  /// Set my position from coordinates
  void setPositionLatLon(
    double lat,
    double lon, {
    String symbolTable = '/',
    String symbolCode = '-',
  }) {
    _myPosition = Position(
      latitude: lat,
      longitude: lon,
      symbolTable: symbolTable,
      symbolCode: symbolCode,
    );
  }

  /// Set comment for position beacons
  void setComment(String comment) {
    _comment = comment;
  }

  /// Set destination callsign (default: APRS)
  void setDestination(String dest) {
    _destination = dest.toUpperCase();
  }

  // ============ Getters ============

  String? get myCallsign => _myCallsign;
  int get mySsid => _mySsid;

  /// My full callsign as used on air, e.g. "N0CALL-7" (or "N0CALL" for SSID 0)
  String? get myFullCallsign {
    final call = _myCallsign;
    if (call == null || call.isEmpty) return null;
    return _mySsid == 0 ? call : '$call-$_mySsid';
  }

  Position? get myPosition => _myPosition;
  List<String> get digipeaters => List.unmodifiable(_digipeaters);
  bool get isTransmitting => _isTransmitting;
  bool get isReceiving => _pcmSubscription != null;
  int get packetsReceived => _packetsReceived;
  int get packetsDecoded => _packetsDecoded;
  int get packetErrors => _packetErrors;

  /// Most recently decoded packets, oldest first
  List<AprsPacket> get recentPackets => List.unmodifiable(_recentPackets);

  // ============ Streams ============

  /// Stream of received and parsed APRS packets
  Stream<AprsPacket> get packetStream => _packetController.stream;

  /// Stream of raw AX.25 frames (without FCS, CRC already verified)
  Stream<Uint8List> get rawPacketStream => _rawPacketController.stream;

  /// Stream of TX state changes
  Stream<bool> get txStateStream => _txStateController.stream;

  // ============ RX Control ============

  /// Start receiving APRS packets
  void startReceiving() {
    if (_pcmSubscription != null) return;

    // Create demodulator with packet handler
    _demodulator = DualAfskDemodulator(
      onPacket: handleFrame,
    );

    // Subscribe to decoded PCM stream
    _pcmSubscription = _audioService.decodedPcmStream.listen(
      (samples) {
        _demodulator?.addSamplesInt16(samples);
      },
      onError: (error) {
        debugPrint('[AprsService] PCM stream error: $error');
      },
    );

    debugPrint('[AprsService] Started receiving');
  }

  /// Stop receiving APRS packets
  void stopReceiving() {
    _pcmSubscription?.cancel();
    _pcmSubscription = null;
    _demodulator?.reset();
    debugPrint('[AprsService] Stopped receiving');
  }

  /// Handle a received AX.25 frame from the demodulator.
  ///
  /// The demodulator has already verified the CRC and strips the 2 FCS
  /// bytes, so [frame] is address + control + PID + info field.
  @visibleForTesting
  void handleFrame(Uint8List frame) {
    _packetsReceived++;
    _rawPacketController.add(frame);

    final aprsPacket = AprsParser.parseAx25(frame);
    if (aprsPacket == null) {
      _packetErrors++;
      return;
    }

    _packetsDecoded++;
    _recentPackets.add(aprsPacket);
    if (_recentPackets.length > maxRecentPackets) {
      _recentPackets.removeAt(0);
    }
    _packetController.add(aprsPacket);

    debugPrint('[AprsService] Decoded: ${aprsPacket.toTnc2()}');
  }

  // ============ TX Control ============

  /// Send a position beacon
  Future<void> sendPositionBeacon() async {
    if (_myCallsign == null || _myPosition == null) {
      throw StateError('Callsign and position must be set before transmitting');
    }

    final packet = AprsPacketBuilder()
        .source(_myCallsign!, ssid: _mySsid)
        .destination(_destination)
        .path(_digipeaters)
        .position(_myPosition!)
        .withComment(_comment)
        .buildPositionBeacon();

    await _transmitPacket(packet);
  }

  /// Send an APRS message
  ///
  /// Without [messageNumber] no ack is requested. For acked messages with
  /// retries use AprsMessageService.
  Future<void> sendMessage(String targetCallsign, String messageBody,
      {String? messageNumber, String? replyAck}) async {
    await sendMessagePacket(MessagePacket.create(
      targetCallsign: targetCallsign,
      messageBody: messageBody,
      messageNumber: messageNumber,
      replyAck: replyAck,
    ));
  }

  /// Send a message acknowledgment.
  ///
  /// [messageNumber] is the received message id, echoed verbatim.
  Future<void> sendAck(String targetCallsign, String messageNumber) async {
    await sendMessagePacket(MessagePacket.ack(
      targetCallsign: targetCallsign,
      messageNumber: messageNumber,
    ));
  }

  /// Send a message, ack or rej packet
  Future<void> sendMessagePacket(MessagePacket message) async {
    if (_myCallsign == null) {
      throw StateError('Callsign must be set before transmitting');
    }

    final packet = AprsPacket(
      source: Callsign.withSsid(_myCallsign!, _mySsid),
      destination: Callsign(_destination),
      digipeaters: _digipeaters.map((d) => Digipeater(d)).toList(),
      dti: ':',
      payload: Uint8List.fromList(message.toBytes()),
      type: AprsType.message,
      message: message,
    );

    await _transmitPacket(packet);
  }

  /// Queue an APRS packet for transmission using the ESP32's native AFSK
  /// generation (Opus would corrupt AFSK). Completes when the transmission
  /// is expected to be finished.
  Future<void> _transmitPacket(AprsPacket packet) {
    final result = _txQueue.then((_) => _doTransmit(packet));
    // Keep the queue alive even if this transmission fails
    _txQueue = result.catchError((Object _) {});
    return result;
  }

  Future<void> _doTransmit(AprsPacket packet) async {
    _isTransmitting = true;
    _txStateController.add(true);

    try {
      // Don't key up on top of a packet we are currently receiving
      await _waitForClearChannel();

      // Build AX.25 packet with CRC
      final ax25Packet = Ax25Packet(
        destination: packet.destination.toString(),
        source: packet.source.toString(),
        path: packet.digipeaters.map((d) => d.toString()).toList(),
        payload: packet.payload,
      );

      // Get frame bytes with CRC (ESP32 will generate AFSK)
      final frameWithCrc = ax25Packet.rawBytes;
      debugPrint('[AprsService] TX ${packet.toTnc2()} '
          '(${frameWithCrc.length} byte AX.25 frame)');

      // Send directly to ESP32 - it handles PTT, AFSK generation, and everything.
      // Completes when the firmware reports the transmission finished, so the
      // next queued frame isn't sent while it is still keyed up.
      final sent = await _radioService.sendAprsPacket(frameWithCrc,
          timeout: estimateTxDuration(frameWithCrc.length) + const Duration(seconds: 2));
      if (!sent) {
        throw StateError('Radio did not transmit the APRS packet');
      }
    } finally {
      _isTransmitting = false;
      _txStateController.add(false);
    }
  }

  Future<void> _waitForClearChannel() async {
    const maxWait = Duration(seconds: 5);
    final start = DateTime.now();
    while ((_demodulator?.dcd ?? false) &&
        DateTime.now().difference(start) < maxWait) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Estimated air time for a frame, matching the firmware's TX sequence
  /// (kv4p_ht_esp32_wroom_32.ino transmitAprs / afsk_modulator.h, firmware 18):
  /// ~50 ms to switch to TX + 1250 ms of flags (AFSK_TXDELAY_MS; the SA818
  /// passes no audio for most of that) + frame (+ bit stuffing) + 6 tail flags
  /// + 120 ms tail before unkeying (TX_TAIL_MS). Used as the timeout while
  /// waiting for the firmware's APRS_TX_DONE.
  @visibleForTesting
  static Duration estimateTxDuration(int frameLengthWithCrc) {
    const preambleFlags = 150; // 1250 ms at 1200 baud
    const postambleFlags = 6;
    const fixedOverheadMs = 50 + 120;
    // Worst case bit stuffing adds one bit per 5 data bits; ~3% is typical
    final bits = (preambleFlags + postambleFlags) * 8 +
        (frameLengthWithCrc * 8 * 1.05).ceil();
    final airMs = (bits * 1000 / 1200).ceil();
    return Duration(milliseconds: fixedOverheadMs + airMs + 200);
  }

  // ============ Statistics ============

  /// Get demodulator statistics
  Map<String, int> getDemodulatorStats() {
    return {
      'packetsReceived': _packetsReceived,
      'packetsDecoded': _packetsDecoded,
      'packetErrors': _packetErrors,
      'demod0dB': _demodulator?.count0dB ?? 0,
      'demod6dB': _demodulator?.count6dB ?? 0,
      'demodBoth': _demodulator?.countBoth ?? 0,
    };
  }

  /// Reset statistics
  void resetStats() {
    _packetsReceived = 0;
    _packetsDecoded = 0;
    _packetErrors = 0;
    _demodulator?.resetStats();
  }

  // ============ Lifecycle ============

  /// Dispose resources
  void dispose() {
    stopReceiving();
    _packetController.close();
    _rawPacketController.close();
    _txStateController.close();
  }
}
