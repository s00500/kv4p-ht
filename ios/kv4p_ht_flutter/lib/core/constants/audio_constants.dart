/// Audio constants for KV4P-HT
/// 8kHz sample rate for voice/radio (telephone quality, lower BLE bandwidth)
class AudioConstants {
  AudioConstants._();

  /// Sample rate for Opus codec (Hz)
  static const int sampleRate = 8000;

  /// Opus frame size in samples (40ms at 8kHz)
  static const int opusFrameSize = 320;

  /// Number of audio channels (mono)
  static const int channels = 1;

  /// Frame duration in milliseconds
  static const int frameDurationMs = 40;

  /// Bits per sample for PCM audio
  static const int bitsPerSample = 16;
}
