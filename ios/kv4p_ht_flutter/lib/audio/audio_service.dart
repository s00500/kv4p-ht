import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_sound/flutter_sound.dart';
// ignore: depend_on_referenced_packages
import 'package:logger/logger.dart' show Level;
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;
import 'package:opus_dart/opus_dart.dart' as opus_dart;
import 'package:record/record.dart';
import 'package:kv4p_ht/core/constants/audio_constants.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';

/// Set to true to enable verbose logging for debugging
const bool _kDebugLogging = false;

/// Audio statistics for debug display
class AudioStats {
  final int framesReceived;
  final int framesDecoded;
  final int framesFed;
  final int underruns;
  final int decodeErrors;
  final int queueDepth;
  final int minQueueDepth;
  final int maxQueueDepth;
  final int maxFrameGapMs;
  final int gapsOver60ms;

  const AudioStats({
    required this.framesReceived,
    required this.framesDecoded,
    required this.framesFed,
    required this.underruns,
    required this.decodeErrors,
    required this.queueDepth,
    required this.minQueueDepth,
    required this.maxQueueDepth,
    required this.maxFrameGapMs,
    required this.gapsOver60ms,
  });
}

/// Audio service for capturing microphone and playing speaker audio
class AudioService implements M17Microphone {
  bool _isInitialized = false;
  bool _isRecording = false;
  bool _isPlaying = false;

  final FlutterSoundPlayer _player = FlutterSoundPlayer(logLevel: Level.off);
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _recordingSubscription;
  Function(Uint8List)? _onOpusFrame;
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);
  OpusCodec? _codec;

  // Jitter buffer for smoothing audio playback
  final Queue<Uint8List> _audioQueue = Queue<Uint8List>();
  bool _isFeeding = false;
  bool _isStartingPlayback = false;  // Guard against concurrent startPlayback calls

  // Pre-buffer threshold: accumulate this many frames before starting playback.
  // BLE delivers the radio's steady 50 frames/s in bursts (gaps of 60-120 ms were measured), so a
  // single frame of headroom underran constantly. 4 frames = 80 ms.
  static const int _preBufferFrames = 4;

  // If the backlog grows beyond this (a long BLE stall followed by a burst, or slow clock drift between
  // the radio and the phone), drop the oldest audio so latency does not keep growing.
  static const int _maxQueuedFrames = 20; // 400 ms
  static const int _queueTrimTarget = 5;

  // Microphone level into the encoder. iOS voiceChat mode applies AGC and delivers speech peaks near
  // full scale, but the radio's mic input clips above about -23 dBFS: the firmware limits peaks to that
  // (since firmware 18), and this keeps typical speech close to the limit instead of 20 dB above it.
  static const double _txGain = 0.25;

  // Speaker level for received audio. The radio delivers a full-deviation (3 kHz) tone at about -7 dBFS
  // and normal speech 10-15 dB below that, which is quiet on a phone speaker in voice-chat mode. Playback
  // gets +12 dB through a soft limiter (tanh), so loud stations round off instead of clipping hard. The
  // APRS demodulator still gets the unmodified audio.
  static const double _rxGain = 4.0;
  static final Int16List _rxGainTable = _buildRxGainTable();

  static Int16List _buildRxGainTable() {
    const ceiling = 32000.0;
    final t = Int16List(65536);
    for (var i = 0; i < 65536; i++) {
      final x = (i - 32768).toDouble();
      final e = math.exp(2 * _rxGain * x / ceiling);
      t[i] = (ceiling * (e - 1) / (e + 1)).round(); // ceiling * tanh(gain * x / ceiling)
    }
    return t;
  }

  // === DIAGNOSTIC COUNTERS ===
  int _framesReceived = 0;
  int _framesDecoded = 0;
  int _framesFed = 0;
  int _underrunCount = 0;
  int _decodeErrors = 0;
  DateTime? _lastStatsTime;
  int _minQueueDepth = 999;
  int _maxQueueDepth = 0;

  // Frame arrival timing diagnostics
  DateTime? _lastFrameTime;
  int _maxFrameGapMs = 0;
  int _lateFrames = 0;  // Count gaps > 30ms (1.5x expected 20ms)

  final _audioStreamController = StreamController<Uint8List>.broadcast();
  final _statsController = StreamController<AudioStats>.broadcast();
  final _decodedPcmController = StreamController<Int16List>.broadcast();

  /// Stream of audio statistics for debug HUD
  Stream<AudioStats> get statsStream => _statsController.stream;

  /// Stream of captured PCM audio data (for encoding to Opus)
  Stream<Uint8List> get audioStream => _audioStreamController.stream;

  /// Stream of decoded PCM audio for APRS demodulation
  /// This outputs Int16List samples at 16kHz after Opus decoding
  Stream<Int16List> get decodedPcmStream => _decodedPcmController.stream;

  /// Whether the audio service is initialized
  bool get isInitialized => _isInitialized;

  /// Whether currently recording
  bool get isRecording => _isRecording;

  /// Whether currently playing
  bool get isPlaying => _isPlaying;

  /// Initialize audio service
  Future<void> initialize() async {
    if (_isInitialized) {
      if (_kDebugLogging) print('[AudioService] Already initialized');
      return;
    }

    if (_kDebugLogging) print('[AudioService] Initializing...');

    // Configure audio session for voice chat
    final session = await AudioSession.instance;
    await session.configure(AudioSessionConfiguration(
      avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
      avAudioSessionCategoryOptions:
          AVAudioSessionCategoryOptions.allowBluetooth |
          AVAudioSessionCategoryOptions.defaultToSpeaker,
      avAudioSessionMode: AVAudioSessionMode.voiceChat,
    ));

    await session.setActive(true);
    if (_kDebugLogging) print('[AudioService] Audio session configured');

    // Initialize Opus library
    opus_dart.initOpus(await opus_flutter.load());
    if (_kDebugLogging) print('[AudioService] Opus library loaded');

    // Initialize Opus codec
    _codec = OpusCodec();
    _codec!.initialize();
    if (_kDebugLogging) print('[AudioService] Opus codec initialized');

    // Initialize player
    await _player.openPlayer();
    if (_kDebugLogging) print('[AudioService] Player opened');

    _isInitialized = true;
    if (_kDebugLogging) print('[AudioService] Initialization complete');
  }

  /// Start capturing microphone audio and encoding to Opus
  /// [onOpusFrame] callback receives encoded Opus frames ready for transmission
  Future<void> startRecording({required Function(Uint8List) onOpusFrame}) async {
    if (!_isInitialized || _isRecording) return;

    if (_kDebugLogging) print('[AudioService] Starting recording...');
    _onOpusFrame = onOpusFrame;
    _pcmBuffer.clear();

    try {
      // Configure recorder for 16kHz mono PCM (matching Opus encoder settings)
      final stream = await _recorder.startStream(RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: AudioConstants.sampleRate,
        numChannels: AudioConstants.channels,
        bitRate: AudioConstants.sampleRate * AudioConstants.bitsPerSample,
      ));

      _isRecording = true;
      if (_kDebugLogging) print('[AudioService] Recording started at ${AudioConstants.sampleRate}Hz');

      // Bytes per frame: 320 samples * 2 bytes per sample = 640 bytes
      final bytesPerFrame = AudioConstants.opusFrameSize * 2;

      _recordingSubscription = stream.listen(
        (data) {
          _pcmBuffer.add(data);

          // Process complete frames
          while (_pcmBuffer.length >= bytesPerFrame) {
            final allBytes = _pcmBuffer.takeBytes();
            final frameBytes = Uint8List.fromList(allBytes.sublist(0, bytesPerFrame));

            // Put remaining bytes back
            if (allBytes.length > bytesPerFrame) {
              _pcmBuffer.add(allBytes.sublist(bytesPerFrame));
            }

            // Convert to Int16List, apply TX gain and encode
            final pcm = Int16List.view(frameBytes.buffer);
            for (var i = 0; i < pcm.length; i++) {
              pcm[i] = (pcm[i] * _txGain).round();
            }
            final opus = _codec!.encode(pcm);
            _onOpusFrame?.call(opus);
          }
        },
        onError: (error) {
          if (_kDebugLogging) print('[AudioService] Recording stream error: $error');
        },
        onDone: () {
          if (_kDebugLogging) print('[AudioService] Recording stream ended');
        },
      );
    } catch (e) {
      if (_kDebugLogging) print('[AudioService] Failed to start recording: $e');
      _isRecording = false;
    }
  }

  /// Start capturing microphone audio as raw 16 kHz mono PCM16 (little-endian byte chunks as the recorder
  /// delivers them), without the Opus encoder and without the FM TX gain. Used by M17, which encodes
  /// with Codec2. Stop with [stopRecording]. Returns false if recording could not be started.
  @override
  Future<bool> startPcmRecording({required void Function(Uint8List pcm16k) onPcm}) async {
    if (!_isInitialized || _isRecording) return false;

    try {
      final stream = await _recorder.startStream(RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: AudioConstants.sampleRate,
        numChannels: AudioConstants.channels,
        bitRate: AudioConstants.sampleRate * AudioConstants.bitsPerSample,
      ));
      _isRecording = true;
      // A stream error ends the audio; M17 then sends silence until PTT is released.
      _recordingSubscription = stream.listen(onPcm, onError: (Object _) {});
      return true;
    } catch (_) {
      _isRecording = false;
      return false;
    }
  }

  /// Stop capturing microphone audio
  @override
  Future<void> stopRecording() async {
    if (!_isRecording) return;

    if (_kDebugLogging) print('[AudioService] Stopping recording...');
    _isRecording = false;

    await _recordingSubscription?.cancel();
    _recordingSubscription = null;
    await _recorder.stop();

    _onOpusFrame = null;
    _pcmBuffer.clear();

    if (_kDebugLogging) print('[AudioService] Recording stopped');
  }

  /// Start playing audio stream
  Future<void> startPlayback() async {
    if (!_isInitialized || _isPlaying || _isStartingPlayback) {
      if (_kDebugLogging) print('[AudioService] startPlayback: skipping (init=$_isInitialized, playing=$_isPlaying, starting=$_isStartingPlayback)');
      return;
    }

    _isStartingPlayback = true;
    if (_kDebugLogging) print('[AudioService] Starting player stream...');

    try {
      // Use buffer for smoother playback
      // 16kHz * 1 channel * 2 bytes * 1.0s = 32000 bytes for 1 second buffer
      // This provides enough headroom to absorb BLE timing variations
      await _player.startPlayerFromStream(
        codec: Codec.pcm16,
        sampleRate: AudioConstants.sampleRate,
        numChannels: AudioConstants.channels,
        interleaved: true,
        bufferSize: 32000,
      );

      // Pre-fill the player buffer with queued frames before marking as playing
      // This prevents initial underruns
      if (_audioQueue.isNotEmpty) {
        int prefilled = 0;
        // Combine all pre-buffered frames into one large chunk
        final prefillBuffer = BytesBuilder(copy: false);
        while (_audioQueue.isNotEmpty && prefilled < 15) {
          prefillBuffer.add(_audioQueue.removeFirst());
          prefilled++;
          _framesFed++;
        }
        if (prefilled > 0) {
          await _player.feedUint8FromStream(prefillBuffer.takeBytes());
          if (_kDebugLogging) print('[AudioService] Pre-filled player with $prefilled frames');
        }
      }

      _isPlaying = true;
      if (_kDebugLogging) print('[AudioService] Player started, starting feed pump');

      // Start the feed pump
      _startFeedPump();
    } catch (e) {
      if (_kDebugLogging) print('[AudioService] Error starting playback: $e');
    } finally {
      _isStartingPlayback = false;
    }
  }

  /// Start the async feed loop
  void _startFeedPump() {
    if (_isFeeding) {
      if (_kDebugLogging) print('[AudioService] Feed pump already running');
      return;
    }
    _isFeeding = true;
    if (_kDebugLogging) print('[AudioService] Starting feed loop');
    _feedLoop();
  }

  /// Async loop that continuously feeds audio from the queue
  /// Combines frames and feeds aggressively to keep player buffer full
  Future<void> _feedLoop() async {
    final combineBuffer = BytesBuilder(copy: false);

    while (_isPlaying) {
      // Track queue depth for diagnostics
      final depth = _audioQueue.length;
      if (depth < _minQueueDepth) _minQueueDepth = depth;
      if (depth > _maxQueueDepth) _maxQueueDepth = depth;

      if (_audioQueue.isNotEmpty) {
        // Combine ALL available frames into one feed for efficiency
        combineBuffer.clear();
        int framesCombined = 0;

        while (_audioQueue.isNotEmpty) {
          combineBuffer.add(_audioQueue.removeFirst());
          framesCombined++;
          _framesFed++;
        }

        if (framesCombined > 0) {
          await _player.feedUint8FromStream(combineBuffer.takeBytes());
        }
      } else {
        // Only count as underrun if we're not recording (TX mode)
        // During TX, empty queue is expected - no incoming audio
        if (!_isRecording) {
          _underrunCount++;
        }
        // Wait briefly before checking again
        await Future.delayed(const Duration(milliseconds: 1));
      }

      // Emit stats every 2 seconds (to UI only, no console logging)
      _emitPeriodicStats();
    }
    _isFeeding = false;
  }

  /// Emit diagnostic stats every 2 seconds (to UI stream only)
  void _emitPeriodicStats() {
    final now = DateTime.now();
    if (_lastStatsTime == null || now.difference(_lastStatsTime!).inSeconds >= 2) {
      final stats = AudioStats(
        framesReceived: _framesReceived,
        framesDecoded: _framesDecoded,
        framesFed: _framesFed,
        underruns: _underrunCount,
        decodeErrors: _decodeErrors,
        queueDepth: _audioQueue.length,
        minQueueDepth: _minQueueDepth,
        maxQueueDepth: _maxQueueDepth,
        maxFrameGapMs: _maxFrameGapMs,
        gapsOver60ms: _lateFrames,
      );

      // Emit to stream for UI (no console logging for performance)
      _statsController.add(stats);

      _lastStatsTime = now;
      // Reset min/max for next period
      _minQueueDepth = _audioQueue.length;
      _maxQueueDepth = _audioQueue.length;
      _maxFrameGapMs = 0;
      _lateFrames = 0;
    }
  }

  /// Queue Opus audio data for playback (decode and buffer)
  void playOpusAudio(Uint8List opusData) {
    _framesReceived++;

    // Track frame arrival timing
    final now = DateTime.now();
    if (_lastFrameTime != null) {
      final gapMs = now.difference(_lastFrameTime!).inMilliseconds;
      if (gapMs > _maxFrameGapMs) _maxFrameGapMs = gapMs;
      if (gapMs > 30) _lateFrames++;  // Expected 20ms, flag if > 30ms
    }
    _lastFrameTime = now;

    if (!_isInitialized || _codec == null) {
      return;
    }

    try {
      // Decode Opus to PCM Int16
      final pcm = _codec!.decode(opusData);
      _framesDecoded++;

      // Emit decoded PCM for APRS processing
      if (_decodedPcmController.hasListener) {
        _decodedPcmController.add(pcm);
      }

      // Apply the playback gain (on a copy) and convert to little-endian bytes
      final out = Int16List(pcm.length);
      for (var i = 0; i < pcm.length; i++) {
        out[i] = _rxGainTable[pcm[i] + 32768];
      }
      final bytes = out.buffer.asUint8List();

      // Add to queue, bounding the backlog (latency)
      _audioQueue.add(bytes);
      if (_audioQueue.length > _maxQueuedFrames) {
        while (_audioQueue.length > _queueTrimTarget) {
          _audioQueue.removeFirst();
        }
      }

      // Auto-start playback after pre-buffering
      if (!_isPlaying && !_isStartingPlayback && _audioQueue.length >= _preBufferFrames) {
        startPlayback();
      }
    } catch (e) {
      _decodeErrors++;
    }
  }

  /// Play PCM audio data directly
  void playAudio(Uint8List pcmData) {
    if (!_isInitialized) return;

    _audioQueue.add(pcmData);

    if (!_isPlaying && _audioQueue.length >= _preBufferFrames) {
      startPlayback();
    }
  }

  /// Encode PCM Int16 data to Opus (VOIP mode for voice)
  /// Returns null if not initialized
  Uint8List? encodePcm(Int16List pcmData) {
    if (!_isInitialized || _codec == null) return null;
    return _codec!.encode(pcmData);
  }

  /// Encode PCM Int16 data to Opus for APRS (Audio mode for tonal signals)
  /// Uses a dedicated encoder optimized for AFSK tones (1200/2200 Hz)
  /// Returns null if not initialized
  Uint8List? encodeAprsPcm(Int16List pcmData) {
    if (!_isInitialized || _codec == null) return null;
    return _codec!.encodeAprs(pcmData);
  }

  /// Stop playing audio
  Future<void> stopPlayback() async {
    if (!_isPlaying) return;

    if (_kDebugLogging) print('[AudioService] Stopping playback...');
    _isPlaying = false;  // This will stop the feed loop
    _isStartingPlayback = false;
    _audioQueue.clear();

    // Wait for feed loop to finish
    while (_isFeeding) {
      await Future.delayed(const Duration(milliseconds: 10));
    }

    await _player.stopPlayer();
    if (_kDebugLogging) print('[AudioService] Playback stopped');
  }

  /// Dispose resources
  Future<void> dispose() async {
    await stopRecording();
    await stopPlayback();
    await _player.closePlayer();
    _recorder.dispose();
    await _audioStreamController.close();
    await _statsController.close();
    await _decodedPcmController.close();
    _codec?.dispose();
    _codec = null;
    _isInitialized = false;
  }
}

/// Opus codec wrapper using opus_dart
class OpusCodec {
  opus_dart.SimpleOpusDecoder? _decoder;
  opus_dart.SimpleOpusEncoder? _encoder;
  opus_dart.SimpleOpusEncoder? _aprsEncoder;  // Separate encoder for APRS
  bool _isInitialized = false;

  static const int sampleRate = AudioConstants.sampleRate;
  static const int channels = AudioConstants.channels;

  /// Initialize Opus encoder and decoder
  void initialize() {
    if (_isInitialized) return;

    _decoder = opus_dart.SimpleOpusDecoder(
      sampleRate: sampleRate,
      channels: channels,
    );

    _encoder = opus_dart.SimpleOpusEncoder(
      sampleRate: sampleRate,
      channels: channels,
      application: opus_dart.Application.voip,  // VOIP mode optimized for voice
    );

    // APRS encoder - use AUDIO mode for better tonal signal preservation
    // VOIP mode has aggressive compression that can damage AFSK tones
    // Note: Android uses VOIP + NARROWBAND, but we can't set bandwidth in opus_dart
    _aprsEncoder = opus_dart.SimpleOpusEncoder(
      sampleRate: sampleRate,  // 16kHz to match ESP32
      channels: channels,
      application: opus_dart.Application.audio,  // AUDIO mode preserves tones better
    );

    _isInitialized = true;
  }

  /// Decode Opus frame to PCM Int16
  Int16List decode(Uint8List opusData) {
    if (!_isInitialized || _decoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _decoder!.decode(input: opusData);
  }

  /// Encode PCM Int16 to Opus (using VOIP mode for voice)
  Uint8List encode(Int16List pcmData) {
    if (!_isInitialized || _encoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _encoder!.encode(input: pcmData);
  }

  /// Encode PCM Int16 to Opus for APRS (using audio mode for tonal signals)
  Uint8List encodeAprs(Int16List pcmData) {
    if (!_isInitialized || _aprsEncoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _aprsEncoder!.encode(input: pcmData);
  }

  /// Dispose resources
  void dispose() {
    if (_isInitialized) {
      _decoder?.destroy();
      _encoder?.destroy();
      _aprsEncoder?.destroy();
    }
    _decoder = null;
    _encoder = null;
    _aprsEncoder = null;
    _isInitialized = false;
  }
}
