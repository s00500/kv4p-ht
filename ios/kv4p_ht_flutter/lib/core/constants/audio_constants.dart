/// Audio constants for KV4P-HT
/// 16kHz sample rate for voice/radio (matching espwalkie proven configuration)
class AudioConstants {
  AudioConstants._();

  /// Sample rate for Opus codec (Hz)
  static const int sampleRate = 16000;

  /// Opus frame size in samples (20ms at 16kHz)
  static const int opusFrameSize = 320;

  /// Number of audio channels (mono)
  static const int channels = 1;

  /// Frame duration in milliseconds
  static const int frameDurationMs = 20;

  /// Bits per sample for PCM audio
  static const int bitsPerSample = 16;
}
