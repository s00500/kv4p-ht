import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;
import 'package:opus_dart/opus_dart.dart' as opus_dart;
import 'package:kv4p_ht/core/constants/audio_constants.dart';

/// Audio service for capturing microphone and playing speaker audio
class AudioService {
  bool _isInitialized = false;
  bool _isRecording = false;
  bool _isPlaying = false;

  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  OpusCodec? _codec;

  // Jitter buffer for smoothing audio playback
  final Queue<Uint8List> _audioQueue = Queue<Uint8List>();
  bool _isFeeding = false;
  bool _isStartingPlayback = false;  // Guard against concurrent startPlayback calls

  // Pre-buffer threshold: accumulate this many frames before starting playback
  // Increased to 5 frames (200ms) for better BLE jitter absorption
  static const int _preBufferFrames = 5;

  // === DIAGNOSTIC COUNTERS ===
  int _framesReceived = 0;
  int _framesDecoded = 0;
  int _framesFed = 0;
  int _underrunCount = 0;
  int _decodeErrors = 0;
  DateTime? _lastStatsTime;
  int _minQueueDepth = 999;
  int _maxQueueDepth = 0;

  final _audioStreamController = StreamController<Uint8List>.broadcast();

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

  /// Start capturing microphone audio
  /// TODO: Implement with proper audio recording library
  Future<void> startRecording() async {
    if (!_isInitialized || _isRecording) return;
    _isRecording = true;
  }

  /// Stop capturing microphone audio
  Future<void> stopRecording() async {
    if (!_isRecording) return;
    _isRecording = false;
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
      // Use larger buffer for smoother playback
      // 48kHz * 1 channel * 2 bytes * 0.2s = 19200 bytes for 200ms buffer
      // This matches 5 frames (40ms each) to absorb BLE jitter
      await _player.startPlayerFromStream(
        codec: Codec.pcm16,
        sampleRate: AudioConstants.sampleRate,
        numChannels: AudioConstants.channels,
        interleaved: true,
        bufferSize: 19200,
      );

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
  /// Feeds multiple frames per iteration to keep up with playback
  Future<void> _feedLoop() async {
    while (_isPlaying) {
      // Track queue depth for diagnostics
      final depth = _audioQueue.length;
      if (depth < _minQueueDepth) _minQueueDepth = depth;
      if (depth > _maxQueueDepth) _maxQueueDepth = depth;

      if (_audioQueue.isNotEmpty) {
        // Feed up to 5 frames per iteration to stay ahead of playback
        int framesToFeed = _audioQueue.length.clamp(1, 5);
        for (int i = 0; i < framesToFeed && _audioQueue.isNotEmpty; i++) {
          final pcmData = _audioQueue.removeFirst();
          try {
            // Use non-blocking feed by not awaiting each one
            _player.feedUint8FromStream(pcmData);
            _framesFed++;
          } catch (e) {
            print('[AUDIO] Feed error: $e');
          }
        }
        // Small yield to allow other async operations
        await Future.delayed(const Duration(milliseconds: 1));
      } else {
        // UNDERRUN: queue empty while playing
        _underrunCount++;
        // Wait a bit before checking again
        await Future.delayed(const Duration(milliseconds: 5));
      }

      // Print stats every 2 seconds
      _printPeriodicStats();
    }
    print('[AUDIO] Feed loop ended. Total fed: $_framesFed, underruns: $_underrunCount');
    _isFeeding = false;
  }

  /// Print diagnostic stats every 2 seconds
  void _printPeriodicStats() {
    final now = DateTime.now();
    if (_lastStatsTime == null || now.difference(_lastStatsTime!).inSeconds >= 2) {
      print('[AUDIO STATS] rcv:$_framesReceived dec:$_framesDecoded fed:$_framesFed '
          'underruns:$_underrunCount decErr:$_decodeErrors '
          'queue:${_audioQueue.length} (min:$_minQueueDepth max:$_maxQueueDepth)');
      _lastStatsTime = now;
      // Reset min/max for next period
      _minQueueDepth = _audioQueue.length;
      _maxQueueDepth = _audioQueue.length;
    }
  }

  /// Queue Opus audio data for playback (decode and buffer)
  void playOpusAudio(Uint8List opusData) {
    _framesReceived++;

    if (!_isInitialized || _codec == null) {
      print('[AUDIO] Not initialized, ignoring audio');
      return;
    }

    try {
      // Decode Opus to PCM Int16
      final pcm = _codec!.decode(opusData);
      _framesDecoded++;

      // Sanity check: expected 1920 samples for 40ms @ 48kHz
      if (pcm.length != 1920 && _framesDecoded <= 5) {
        print('[AUDIO] WARNING: Unexpected PCM length: ${pcm.length} (expected 1920)');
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
    await _audioStreamController.close();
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
      application: opus_dart.Application.audio,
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
