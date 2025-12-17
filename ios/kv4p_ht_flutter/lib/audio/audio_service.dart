import 'dart:async';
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
    if (_isInitialized) return;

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

    // Initialize Opus library
    opus_dart.initOpus(await opus_flutter.load());

    // Initialize Opus codec
    _codec = OpusCodec();
    _codec!.initialize();

    // Initialize player
    await _player.openPlayer();

    _isInitialized = true;
  }

  /// Start capturing microphone audio
  /// TODO: Implement with proper audio recording library
  Future<void> startRecording() async {
    if (!_isInitialized || _isRecording) return;
    _isRecording = true;

    // TODO: Start actual audio recording
    // The captured audio should be:
    // - 48kHz sample rate
    // - Mono (1 channel)
    // - 16-bit PCM or 32-bit float
    // - Emitted in 1920-sample chunks (40ms frames)
  }

  /// Stop capturing microphone audio
  Future<void> stopRecording() async {
    if (!_isRecording) return;
    _isRecording = false;

    // TODO: Stop actual audio recording
  }

  /// Start playing audio stream
  Future<void> startPlayback() async {
    if (!_isInitialized || _isPlaying) return;

    // Start player stream for low-latency PCM playback
    await _player.startPlayerFromStream(
      codec: Codec.pcm16,
      sampleRate: AudioConstants.sampleRate,
      numChannels: AudioConstants.channels,
      interleaved: true,
      bufferSize: 1024,
    );

    _isPlaying = true;
  }

  /// Play Opus audio data (decode and output)
  Future<void> playOpusAudio(Uint8List opusData) async {
    if (!_isInitialized || _codec == null) return;

    // Auto-start playback if not already playing
    if (!_isPlaying) {
      await startPlayback();
    }

    try {
      // Decode Opus to PCM Int16
      final pcm = _codec!.decode(opusData);

      // Convert Int16List to Uint8List (little-endian bytes)
      final bytes = Uint8List.view(pcm.buffer, pcm.offsetInBytes, pcm.lengthInBytes);

      // Feed to player stream
      await _player.feedUint8FromStream(bytes);
    } catch (e) {
      print('[AudioService] Error playing Opus audio: $e');
    }
  }

  /// Play PCM audio data directly
  Future<void> playAudio(Uint8List pcmData) async {
    if (!_isPlaying) return;

    // Feed to player stream
    await _player.feedUint8FromStream(pcmData);
  }

  /// Stop playing audio
  Future<void> stopPlayback() async {
    if (!_isPlaying) return;
    _isPlaying = false;

    await _player.stopPlayer();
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
  /// Input: Opus encoded frame
  /// Output: Int16 PCM samples
  Int16List decode(Uint8List opusData) {
    if (!_isInitialized || _decoder == null) {
      throw StateError('OpusCodec not initialized');
    }

    return _decoder!.decode(input: opusData);
  }

  /// Encode PCM Int16 to Opus
  /// Input: Int16 PCM samples
  /// Output: Opus encoded frame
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
