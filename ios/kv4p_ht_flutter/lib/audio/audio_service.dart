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
  // Set to 1 for minimal latency (start immediately on first frame)
  static const int _preBufferFrames = 1;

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
      // 48kHz * 1 channel * 2 bytes * 0.1s = 9600 bytes for 100ms buffer
      await _player.startPlayerFromStream(
        codec: Codec.pcm16,
        sampleRate: AudioConstants.sampleRate,
        numChannels: AudioConstants.channels,
        interleaved: true,
        bufferSize: 9600,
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
  Future<void> _feedLoop() async {
    int feedCount = 0;
    while (_isPlaying) {
      if (_audioQueue.isNotEmpty) {
        final pcmData = _audioQueue.removeFirst();
        try {
          await _player.feedUint8FromStream(pcmData);
          feedCount++;
          if (feedCount % 25 == 0) {
            print('[AudioService] Fed $feedCount chunks, queue: ${_audioQueue.length}');
          }
        } catch (e) {
          print('[AudioService] Feed error: $e');
        }
      } else {
        // No data available, wait a bit before checking again
        await Future.delayed(const Duration(milliseconds: 5));
      }
    }
    print('[AudioService] Feed loop ended, fed $feedCount total chunks');
    _isFeeding = false;
  }

  /// Queue Opus audio data for playback (decode and buffer)
  void playOpusAudio(Uint8List opusData) {
    if (!_isInitialized || _codec == null) {
      print('[AudioService] Not initialized, ignoring audio');
      return;
    }

    try {
      // Decode Opus to PCM Int16
      final pcm = _codec!.decode(opusData);
      print('[AudioService] Decoded ${opusData.length} bytes -> ${pcm.length} samples');

      // Convert Int16List to Uint8List (little-endian bytes)
      final bytes = Uint8List.fromList(
        pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes)
      );

      // Add to queue
      _audioQueue.add(bytes);
      print('[AudioService] Queue size: ${_audioQueue.length}, isPlaying: $_isPlaying');

      // Auto-start playback after pre-buffering
      if (!_isPlaying && _audioQueue.length >= _preBufferFrames) {
        print('[AudioService] Starting playback (pre-buffer reached)');
        startPlayback();
      }
    } catch (e) {
      print('[AudioService] Error decoding Opus audio: $e');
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
