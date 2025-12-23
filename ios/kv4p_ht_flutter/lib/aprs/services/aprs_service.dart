import 'dart:async';
import 'dart:typed_data';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';
import '../afsk/afsk_multi_demodulator.dart';
import '../afsk/afsk_modulator.dart';
import '../ax25/ax25_decoder.dart';
import '../ax25/ax25_packet.dart';
import '../parser/aprs_packet.dart';
import '../parser/aprs_parser.dart';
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

  // TX state
  bool _isTransmitting = false;
  final AfskModulator _modulator = AfskModulator();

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
    _myCallsign = callsign.toUpperCase();
    _mySsid = ssid;
  }

  /// Set digipeater path (e.g., ['WIDE1-1', 'WIDE2-1'])
  void setDigipeaters(List<String> digis) {
    _digipeaters = digis;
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
  Position? get myPosition => _myPosition;
  bool get isTransmitting => _isTransmitting;
  bool get isReceiving => _pcmSubscription != null;
  int get packetsReceived => _packetsReceived;
  int get packetsDecoded => _packetsDecoded;
  int get packetErrors => _packetErrors;

  // ============ Streams ============

  /// Stream of received and parsed APRS packets
  Stream<AprsPacket> get packetStream => _packetController.stream;

  /// Stream of raw AX.25 packets (for debugging)
  Stream<Uint8List> get rawPacketStream => _rawPacketController.stream;

  /// Stream of TX state changes
  Stream<bool> get txStateStream => _txStateController.stream;

  // ============ RX Control ============

  /// Start receiving APRS packets
  void startReceiving() {
    if (_pcmSubscription != null) return;

    // Create demodulator with packet handler
    _demodulator = DualAfskDemodulator(
      onPacket: _onPacketReceived,
    );

    // Subscribe to decoded PCM stream
    _pcmSubscription = _audioService.decodedPcmStream.listen(
      (samples) {
        _demodulator?.addSamplesInt16(samples);
      },
      onError: (error) {
        print('[AprsService] PCM stream error: $error');
      },
    );

    print('[AprsService] Started receiving');
  }

  /// Stop receiving APRS packets
  void stopReceiving() {
    _pcmSubscription?.cancel();
    _pcmSubscription = null;
    _demodulator?.reset();
    print('[AprsService] Stopped receiving');
  }

  /// Handle received AX.25 packet from demodulator
  void _onPacketReceived(Uint8List rawPacket) {
    _packetsReceived++;
    _rawPacketController.add(rawPacket);

    // Validate CRC and decode
    if (!Ax25Decoder.validateCrc(rawPacket)) {
      _packetErrors++;
      return;
    }

    // Strip CRC for parsing
    final frameBytes = rawPacket.sublist(0, rawPacket.length - 2);

    // Parse AX.25 frame
    final ax25Packet = Ax25Packet.fromBytes(frameBytes);
    if (ax25Packet == null) {
      _packetErrors++;
      return;
    }

    // Parse APRS content
    final aprsPacket = AprsParser.parseAx25(frameBytes);
    if (aprsPacket == null) {
      _packetErrors++;
      return;
    }

    _packetsDecoded++;
    _packetController.add(aprsPacket);

    print('[AprsService] Decoded: ${aprsPacket.source} > ${aprsPacket.destination}');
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
        .widePath()
        .position(_myPosition!)
        .withComment(_comment)
        .buildPositionBeacon();

    await _transmitPacket(packet);
  }

  /// Send an APRS message
  Future<void> sendMessage(String targetCallsign, String messageBody, {String? messageNumber}) async {
    if (_myCallsign == null) {
      throw StateError('Callsign must be set before transmitting');
    }

    final packet = AprsPacketBuilder()
        .source(_myCallsign!, ssid: _mySsid)
        .destination(_destination)
        .widePath()
        .message(targetCallsign, messageBody, msgNumber: messageNumber)
        .buildMessage();

    await _transmitPacket(packet);
  }

  /// Send a message acknowledgment
  Future<void> sendAck(String targetCallsign, String messageNumber) async {
    if (_myCallsign == null) {
      throw StateError('Callsign must be set before transmitting');
    }

    final packet = AprsPacketBuilder()
        .source(_myCallsign!, ssid: _mySsid)
        .destination(_destination)
        .widePath()
        .message(targetCallsign, 'ack$messageNumber')
        .buildMessage();

    await _transmitPacket(packet);
  }

  /// Transmit an APRS packet
  Future<void> _transmitPacket(AprsPacket packet) async {
    if (_isTransmitting) {
      throw StateError('Already transmitting');
    }

    _isTransmitting = true;
    _txStateController.add(true);

    try {
      // Build AX.25 packet with CRC
      final ax25Packet = Ax25Packet(
        destination: packet.destination.toString(),
        source: packet.source.toString(),
        path: packet.digipeaters.map((d) => d.toString()).toList(),
        payload: packet.payload,
      );

      // Get frame bytes with CRC
      final frameWithCrc = ax25Packet.rawBytes;
      print('[AprsService] TX frame: ${frameWithCrc.length} bytes');

      // Prepare modulator and generate AFSK audio
      _modulator.prepareToTransmit(frameWithCrc);
      final audioSamples = _modulator.generateAllSamples();
      print('[AprsService] Generated ${audioSamples.length} audio samples (${(audioSamples.length / 16000.0 * 1000).round()}ms)');

      // Disable filters for clean AFSK transmission
      await _radioService.setFilters(
        preEmphasis: false,
        highPass: false,
        lowPass: false,
      );

      // Start PTT
      await _radioService.startPtt();

      // Wait TX delay for radio to key up
      await Future.delayed(const Duration(milliseconds: 500));

      // Send audio in chunks (Opus frame size = 320 samples = 20ms)
      const samplesPerChunk = 320;
      for (int i = 0; i < audioSamples.length; i += samplesPerChunk) {
        final end = (i + samplesPerChunk).clamp(0, audioSamples.length);
        final chunk = audioSamples.sublist(i, end);

        // Convert Float32 to Int16
        final int16Chunk = Int16List(samplesPerChunk);
        for (int j = 0; j < chunk.length; j++) {
          int16Chunk[j] = (chunk[j] * 32767).round().clamp(-32768, 32767);
        }
        // Zero-pad if last chunk is shorter
        for (int j = chunk.length; j < samplesPerChunk; j++) {
          int16Chunk[j] = 0;
        }

        // Encode to Opus using audio mode (preserves AFSK tones better than VOIP mode)
        final opusData = _audioService.encodeAprsPcm(int16Chunk);
        if (opusData == null) {
          print('[AprsService] Warning: Failed to encode audio chunk');
          continue;
        }

        // Send via radio service
        await _radioService.sendTxAudio(opusData);

        // Pace the transmission to match real-time audio (20ms per frame)
        await Future.delayed(const Duration(milliseconds: 20));
      }

      // Wait for audio to complete playing on ESP32
      // Need extra time for: BLE latency + Opus decode + I2S DMA buffer drain
      // The I2S buffer on ESP32 is 32000 bytes = 1 second at 16kHz
      // Being conservative with 500ms to ensure all audio plays out
      await Future.delayed(const Duration(milliseconds: 500));

      // Stop PTT
      await _radioService.stopPtt();

      final totalChunks = (audioSamples.length / samplesPerChunk).ceil();
      print('[AprsService] Transmitted $totalChunks audio chunks: ${packet.source} > ${packet.destination}');
    } finally {
      _isTransmitting = false;
      _txStateController.add(false);
    }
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
