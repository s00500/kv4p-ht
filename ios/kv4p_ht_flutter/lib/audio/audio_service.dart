import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;
import 'package:opus_dart/opus_dart.dart' as opus_dart;
import 'package:record/record.dart';
import 'package:kv4p_ht/core/constants/audio_constants.dart';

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
class AudioService {
  bool _isInitialized = false;
  bool _isRecording = false;
  bool _isPlaying = false;

  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _recordingSubscription;
  Function(Uint8List)? _onOpusFrame;
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);
  OpusCodec? _codec;

  // Jitter buffer for smoothing audio playback
  final Queue<Uint8List> _audioQueue = Queue<Uint8List>();
  bool _isFeeding = false;
  bool _isStartingPlayback = false;  // Guard against concurrent startPlayback calls

  // Pre-buffer threshold: accumulate this many frames before starting playback
  // Keep minimal for real-time audio (2 frames = 40ms at 20ms/frame)
  static const int _preBufferFrames = 2;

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

  /// Stream of audio statistics for debug HUD
  Stream<AudioStats> get statsStream => _statsController.stream;

  /// Stream of captured PCM audio data (for encoding to Opus)
  Stream<Uint8List> get audioStream => _audioStreamController.stream;

  /// Whether the audio service is initialized
  bool get isInitialized => _isInitialized;

  /// Whether currently recording
  bool get isRecording => _isRecording;

  /// Whether currently playing
  bool get isPlaying => _isPlaying;

  /// Initialize audio service
  Future<void> initialize() async {
    if (_isInitialized) {
      print('[AudioService] Already initialized');
      return;
    }

    print('[AudioService] Initializing...');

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
    print('[AudioService] Audio session configured');

    // Initialize Opus library
    opus_dart.initOpus(await opus_flutter.load());
    print('[AudioService] Opus library loaded');

    // Initialize Opus codec
    _codec = OpusCodec();
    _codec!.initialize();
    print('[AudioService] Opus codec initialized');

    // Initialize player
    await _player.openPlayer();
    print('[AudioService] Player opened');

    _isInitialized = true;
    print('[AudioService] Initialization complete');
  }

  /// Start capturing microphone audio and encoding to Opus
  /// [onOpusFrame] callback receives encoded Opus frames ready for transmission
  Future<void> startRecording({required Function(Uint8List) onOpusFrame}) async {
    if (!_isInitialized || _isRecording) return;

    print('[AudioService] Starting recording...');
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
      print('[AudioService] Recording started at ${AudioConstants.sampleRate}Hz');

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

            // Convert to Int16List and encode
            final pcm = Int16List.view(frameBytes.buffer);
            try {
              final opus = _codec!.encode(pcm);
              _onOpusFrame?.call(opus);
            } catch (e) {
              print('[AudioService] Encode error: $e');
            }
          }
        },
        onError: (error) {
          print('[AudioService] Recording stream error: $error');
        },
        onDone: () {
          print('[AudioService] Recording stream ended');
        },
      );
    } catch (e) {
      print('[AudioService] Failed to start recording: $e');
      _isRecording = false;
    }
  }

  /// Stop capturing microphone audio
  Future<void> stopRecording() async {
    if (!_isRecording) return;

    print('[AudioService] Stopping recording...');
    _isRecording = false;

    await _recordingSubscription?.cancel();
    _recordingSubscription = null;
    await _recorder.stop();

    _onOpusFrame = null;
    _pcmBuffer.clear();

    print('[AudioService] Recording stopped');
  }

  /// Start playing audio stream
  Future<void> startPlayback() async {
    if (!_isInitialized || _isPlaying || _isStartingPlayback) {
      print('[AudioService] startPlayback: skipping (init=$_isInitialized, playing=$_isPlaying, starting=$_isStartingPlayback)');
      return;
    }

    _isStartingPlayback = true;
    print('[AudioService] Starting player stream...');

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
          print('[AudioService] Pre-filled player with $prefilled frames');
        }
      }

      _isPlaying = true;
      print('[AudioService] Player started, starting feed pump');

      // Start the feed pump
      _startFeedPump();
    } catch (e) {
      print('[AudioService] Error starting playback: $e');
    } finally {
      _isStartingPlayback = false;
    }
  }

  /// Start the async feed loop
  void _startFeedPump() {
    if (_isFeeding) {
      print('[AudioService] Feed pump already running');
      return;
    }
    _isFeeding = true;
    print('[AudioService] Starting feed loop');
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
          try {
            await _player.feedUint8FromStream(combineBuffer.takeBytes());
          } catch (e) {
            print('[AUDIO] Feed error: $e');
          }
        }
      } else {
        // UNDERRUN: queue empty while playing
        _underrunCount++;
        // Wait briefly before checking again
        await Future.delayed(const Duration(milliseconds: 1));
      }

      // Print stats every 2 seconds
      _printPeriodicStats();
    }
    print('[AUDIO] Feed loop ended. Total fed: $_framesFed, underruns: $_underrunCount');
    _isFeeding = false;
  }

  /// Emit and print diagnostic stats every 2 seconds
  void _printPeriodicStats() {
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

      // Emit to stream for UI
      _statsController.add(stats);

      // Also print for console debugging
      print('[AUDIO STATS] rcv:$_framesReceived dec:$_framesDecoded fed:$_framesFed '
          'underruns:$_underrunCount decErr:$_decodeErrors '
          'queue:${_audioQueue.length} (min:$_minQueueDepth max:$_maxQueueDepth) '
          'maxGap:${_maxFrameGapMs}ms late:$_lateFrames');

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
      print('[AUDIO] Not initialized, ignoring audio');
      return;
    }

    try {
      // Decode Opus to PCM Int16
      final pcm = _codec!.decode(opusData);
      _framesDecoded++;

      // Sanity check: expected 320 samples for 20ms @ 16kHz
      if (pcm.length != AudioConstants.opusFrameSize) {
        print('[AUDIO] WARNING: Unexpected PCM length: ${pcm.length} (expected ${AudioConstants.opusFrameSize})');
      }

      // Log first few frames and occasional samples for debugging
      if (_framesDecoded <= 3 || _framesDecoded % 100 == 0) {
        // Check PCM amplitude (should see non-zero values for real audio)
        int minVal = 0, maxVal = 0;
        for (int i = 0; i < pcm.length; i++) {
          if (pcm[i] < minVal) minVal = pcm[i];
          if (pcm[i] > maxVal) maxVal = pcm[i];
        }
        print('[AUDIO] Frame $_framesDecoded: opus=${opusData.length}B, pcm=${pcm.length} samples, range=[$minVal..$maxVal]');
      }

      // Convert Int16List to Uint8List (little-endian bytes)
      final bytes = Uint8List.fromList(
        pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes)
      );

      // Add to queue
      _audioQueue.add(bytes);

      // Auto-start playback after pre-buffering
      if (!_isPlaying && !_isStartingPlayback && _audioQueue.length >= _preBufferFrames) {
        print('[AUDIO] Pre-buffer reached (${_audioQueue.length} frames), starting playback');
        startPlayback();
      }
    } catch (e) {
      _decodeErrors++;
      if (_decodeErrors <= 10) {
        print('[AUDIO] Decode error #$_decodeErrors: $e (input: ${opusData.length} bytes)');
      }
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

  /// Stop playing audio
  Future<void> stopPlayback() async {
    if (!_isPlaying) return;

    print('[AudioService] Stopping playback...');
    _isPlaying = false;  // This will stop the feed loop
    _isStartingPlayback = false;
    _audioQueue.clear();

    // Wait for feed loop to finish
    while (_isFeeding) {
      await Future.delayed(const Duration(milliseconds: 10));
    }

    await _player.stopPlayer();
    print('[AudioService] Playback stopped');
  }

  /// Dispose resources
  Future<void> dispose() async {
    await stopRecording();
    await stopPlayback();
    await _player.closePlayer();
    _recorder.dispose();
    await _audioStreamController.close();
    await _statsController.close();
    _codec?.dispose();
    _codec = null;
    _isInitialized = false;
  }
}

/// Opus codec wrapper using opus_dart
class OpusCodec {
  opus_dart.SimpleOpusDecoder? _decoder;
  opus_dart.SimpleOpusEncoder? _encoder;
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

    _isInitialized = true;
  }

  /// Decode Opus frame to PCM Int16
  Int16List decode(Uint8List opusData) {
    if (!_isInitialized || _decoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _decoder!.decode(input: opusData);
  }

  /// Encode PCM Int16 to Opus
  Uint8List encode(Int16List pcmData) {
    if (!_isInitialized || _encoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _encoder!.encode(input: pcmData);
  }

  /// Dispose resources
  void dispose() {
    if (_isInitialized) {
      _decoder?.destroy();
      _encoder?.destroy();
    }
    _decoder = null;
    _encoder = null;
    _isInitialized = false;
  }
}
