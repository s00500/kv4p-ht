import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:path_provider/path_provider.dart';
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

      // Prepare modulator and generate AFSK audio at 48kHz (smooth waveforms)
      _modulator.prepareToTransmit(frameWithCrc);
      final audioSamples48k = _modulator.generateAllSamples();

      // Resample from 48kHz to 16kHz (ratio 3:1) to match ESP32 decoder
      final audioSamples = _resample48kTo16k(audioSamples48k);
      print('[AprsService] Generated ${audioSamples48k.length} samples @ 48kHz -> ${audioSamples.length} samples @ 16kHz (${(audioSamples.length / 16000.0 * 1000).round()}ms)');

      // DEBUG: Save pre-Opus audio to file for analysis
      await _saveDebugAudio(audioSamples, '16k_pre_opus');

      // Disable filters for clean AFSK transmission
      await _radioService.setFilters(
        preEmphasis: false,
        highPass: false,
        lowPass: false,
      );

      // Start PTT
      await _radioService.startPtt();

      // Send silent frames before data (like Android app does)
      // This keeps the audio pipeline flowing and radio transmitting stably
      await _sendSilentFrames(1100);

      // Send audio in chunks (Opus frame size = 320 samples = 20ms at 16kHz, matching ESP32)
      const samplesPerChunk = 320;
      final totalChunks = (audioSamples.length / samplesPerChunk).ceil();
      print('[AprsService] Sending $totalChunks audio chunks...');

      int chunksSent = 0;
      final txStart = DateTime.now();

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
          print('[AprsService] Warning: Failed to encode audio chunk $chunksSent');
          continue;
        }

        // DEBUG: Log first few frame sizes
        if (chunksSent < 5) {
          print('[AprsService] DEBUG: Opus frame $chunksSent = ${opusData.length} bytes');
        }

        // Send via radio service
        await _radioService.sendTxAudio(opusData);
        chunksSent++;

        // Pace the transmission to match real-time audio (20ms per frame at 16kHz)
        await Future.delayed(const Duration(milliseconds: 20));
      }

      final txDuration = DateTime.now().difference(txStart).inMilliseconds;
      print('[AprsService] Sent $chunksSent chunks in ${txDuration}ms');

      // Send silent frames after data (like Android app does)
      // This ensures all audio has played before releasing PTT
      await _sendSilentFrames(700);

      // Stop PTT
      await _radioService.stopPtt();

      print('[AprsService] TX complete: ${packet.source} > ${packet.destination}');
    } finally {
      _isTransmitting = false;
      _txStateController.add(false);
    }
  }

  /// Send silent Opus frames for specified duration
  /// This keeps the audio pipeline active during transmission
  Future<void> _sendSilentFrames(int durationMs) async {
    const samplesPerChunk = 320;  // 20ms at 16kHz (matching ESP32)
    final silentChunk = Int16List(samplesPerChunk);  // All zeros = silence
    final numFrames = durationMs ~/ 20;  // 20ms per frame

    for (int i = 0; i < numFrames; i++) {
      final opusData = _audioService.encodeAprsPcm(silentChunk);
      if (opusData != null) {
        await _radioService.sendTxAudio(opusData);
      }
      // Small delay to pace transmission
      await Future.delayed(const Duration(milliseconds: 20));
    }
  }

  /// Save debug audio to file for analysis
  Future<void> _saveDebugAudio(Float32List samples, String name) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final path = '${dir.path}/aprs_debug_${name}_$timestamp.wav';

      // Write WAV file
      final file = File(path);
      final sink = file.openWrite();

      final numSamples = samples.length;
      const sampleRate = 16000;
      final dataSize = numSamples * 2;
      final fileSize = 36 + dataSize;

      // WAV header
      sink.add([0x52, 0x49, 0x46, 0x46]); // RIFF
      sink.add(_int32le(fileSize));
      sink.add([0x57, 0x41, 0x56, 0x45]); // WAVE
      sink.add([0x66, 0x6D, 0x74, 0x20]); // fmt
      sink.add(_int32le(16)); // chunk size
      sink.add(_int16le(1));  // PCM format
      sink.add(_int16le(1));  // mono
      sink.add(_int32le(sampleRate));
      sink.add(_int32le(sampleRate * 2)); // byte rate
      sink.add(_int16le(2));  // block align
      sink.add(_int16le(16)); // bits per sample
      sink.add([0x64, 0x61, 0x74, 0x61]); // data
      sink.add(_int32le(dataSize));

      // Audio data
      final bytes = ByteData(dataSize);
      for (int i = 0; i < numSamples; i++) {
        final sample = (samples[i] * 32767).round().clamp(-32768, 32767);
        bytes.setInt16(i * 2, sample, Endian.little);
      }
      sink.add(bytes.buffer.asUint8List());

      await sink.close();
      print('[AprsService] DEBUG: Saved audio to $path');
    } catch (e) {
      print('[AprsService] DEBUG: Failed to save audio: $e');
    }
  }

  List<int> _int16le(int value) => [value & 0xFF, (value >> 8) & 0xFF];
  List<int> _int32le(int value) => [
    value & 0xFF, (value >> 8) & 0xFF,
    (value >> 16) & 0xFF, (value >> 24) & 0xFF
  ];

  /// Resample audio from 48kHz to 16kHz (ratio 3:1)
  /// Uses simple averaging for anti-aliasing
  Float32List _resample48kTo16k(Float32List input) {
    final outputLength = input.length ~/ 3;
    final output = Float32List(outputLength);

    for (int i = 0; i < outputLength; i++) {
      final srcIndex = i * 3;
      // Average 3 samples for simple low-pass anti-aliasing
      if (srcIndex + 2 < input.length) {
        output[i] = (input[srcIndex] + input[srcIndex + 1] + input[srcIndex + 2]) / 3.0;
      } else if (srcIndex < input.length) {
        output[i] = input[srcIndex];
      }
    }

    return output;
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
