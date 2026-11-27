import 'dart:math' as math;
import 'dart:typed_data';

/// Automatic gain control for the Codec2 input: 8 kHz audio in 20 ms frames (160 samples).
///
/// Microphone levels vary a lot between phones and talkers. On the first iPhone test, speech arrived around
/// -40 dBFS (peaks -25 dBFS), so Codec2 got almost nothing and the decoded voice was ~30 dB too quiet; a
/// loud talker can also reach full scale. Codec2 keeps the input level and loses quality when it is very
/// low, so the level is normalised here.
///
/// Each frame's RMS level is compared with a noise floor estimate; only frames clearly above it (speech)
/// move the speech envelope, which follows louder frames fast (attack) and quieter ones slowly (release,
/// ~1.3 s), so the gain holds during pauses and does not pump the background noise up. The gain brings
/// the envelope to [targetDbfs], within [minGainDb]..[maxGainDb], ramps linearly across each frame, and a
/// soft limiter above -6 dBFS keeps peaks from clipping. Tuned offline through codec2 1.2 (c2enc/c2dec)
/// with the recorded iPhone audio and synthetic speech from -45 to 0 dBFS: all come out with 20 ms speech
/// frames at p95 -12 to -15 dBFS.
class M17Agc {
  static const int frameSamples = 160;

  /// Target for the speech envelope (upper envelope of 20 ms frame levels).
  static const double targetDbfs = -16;
  static const double minGainDb = -10;
  static const double maxGainDb = 30;

  /// A frame counts as speech above max(gateDbfs, noise floor + gateAboveNoiseDb).
  static const double gateDbfs = -65;
  static const double gateAboveNoiseDb = 10;

  /// Envelope smoothing per speech frame: towards louder frames / towards quieter frames.
  static const double attack = 0.6;
  static const double release = 0.015;

  /// Noise floor: follows quieter frames quickly and rises by this much per frame otherwise.
  static const double noiseRiseDb = 0.05;

  /// Soft limiter: linear up to the knee (-6 dBFS), then tanh towards full scale.
  static const double knee = 16384;
  static const double _fullScale = 32767;

  double? _noiseDb;
  double? _envDb;
  double _gainDb = 0;
  double _gain = 1;

  /// Gain applied at the end of the last frame, in dB.
  double get gainDb => _gainDb;

  /// Scales one frame of [frameSamples] samples (raw, unclipped) and writes PCM16 to [out] at [offset].
  void process(Float64List frame, Int16List out, int offset) {
    assert(frame.length == frameSamples);
    var sum = 0.0;
    for (final v in frame) {
      sum += v * v;
    }
    final level = 10 * math.log(sum / frameSamples / (32768.0 * 32768.0) + 1e-24) / math.ln10;

    final noise = _noiseDb;
    _noiseDb = noise == null ? level : (level < noise ? noise + 0.5 * (level - noise) : noise + noiseRiseDb);
    if (level > math.max(gateDbfs, _noiseDb! + gateAboveNoiseDb)) {
      final env = _envDb;
      _envDb = env == null ? level : env + (level > env ? attack : release) * (level - env);
      _gainDb = (targetDbfs - _envDb!).clamp(minGainDb, maxGainDb).toDouble();
    }

    final start = _gain;
    final end = math.pow(10, _gainDb / 20).toDouble();
    for (var i = 0; i < frameSamples; i++) {
      final g = start + (end - start) * (i + 1) / frameSamples;
      out[offset + i] = _limit(frame[i] * g);
    }
    _gain = end;
  }

  static int _limit(double v) {
    final a = v.abs();
    if (a > knee) {
      final soft = knee + (_fullScale - knee) * _tanh((a - knee) / (_fullScale - knee));
      v = v < 0 ? -soft : soft;
    }
    final r = v.round();
    return r > 32767 ? 32767 : (r < -32768 ? -32768 : r);
  }

  static double _tanh(double x) {
    final e = math.exp(-2 * x);
    return (1 - e) / (1 + e);
  }
}
