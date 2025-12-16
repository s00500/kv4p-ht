/// Audio constants for KV4P-HT
/// Based on Opus configuration in Android app
class AudioConstants {
  AudioConstants._();

  /// Sample rate for Opus codec (Hz)
  static const int sampleRate = 48000;

  /// Opus frame size in samples (40ms at 48kHz)
  static const int opusFrameSize = 1920;

  /// Number of audio channels (mono)
  static const int channels = 1;

  /// Frame duration in milliseconds
  static const int frameDurationMs = 40;

  /// Bits per sample for PCM audio
  static const int bitsPerSample = 16;
}
