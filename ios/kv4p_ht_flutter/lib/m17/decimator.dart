import 'dart:math' as math;
import 'dart:typed_data';

/// Streaming 16 kHz -> 8 kHz sample rate converter for the Codec2 encoder.
///
/// The microphone runs at 16 kHz for the Opus path; Codec2 needs 8 kHz. Dropping every second sample
/// would fold everything between 4 and 8 kHz back into the voice band, so the input first goes through
/// a linear-phase FIR low-pass (Kaiser windowed sinc): flat to 3.4 kHz, at least 60 dB down from
/// 4.4 kHz. What lies between 4.0 and 4.4 kHz aliases to 3.6 to 4.0 kHz, above the speech band Codec2
/// codes well. Only the kept output samples are computed. Group delay: 29 input samples (1.8 ms).
class Decimator16kTo8k {
  static const int inputRate = 16000;
  static const int outputRate = 8000;

  static const double passbandHz = 3400;
  static const double stopbandHz = 4400;
  static const int numTaps = 59;

  /// Kaiser beta for about 60 dB stopband attenuation (0.1102 * (60 - 8.7)).
  static const double kaiserBeta = 5.65;

  /// Filter coefficients, normalized to unity gain at DC.
  static final Float64List taps = _designTaps();

  // History of the last numTaps inputs, stored twice so the dot product never wraps.
  final Float64List _hist = Float64List(2 * numTaps);
  int _pos = 0;
  bool _skipNext = false;

  /// Feeds 16 kHz samples and returns the 8 kHz samples they complete (about half as many). The
  /// stream may be split anywhere; state carries over between calls.
  Float64List process(Int16List input) {
    final count = _skipNext ? input.length ~/ 2 : (input.length + 1) ~/ 2;
    final out = Float64List(count);
    var o = 0;
    final h = taps;
    for (var i = 0; i < input.length; i++) {
      final x = input[i].toDouble();
      final p = _pos;
      _hist[p] = x;
      _hist[p + numTaps] = x;
      _pos = p + 1 == numTaps ? 0 : p + 1;
      if (_skipNext) {
        _skipNext = false;
        continue;
      }
      _skipNext = true;
      // x[n - k] is at p + numTaps - k (k = 0 newest).
      var acc = 0.0;
      final base = p + numTaps;
      for (var k = 0; k < numTaps; k++) {
        acc += h[k] * _hist[base - k];
      }
      out[o++] = acc;
    }
    return out;
  }

  /// Clears the filter history (start of a new stream).
  void reset() {
    _hist.fillRange(0, _hist.length, 0);
    _pos = 0;
    _skipNext = false;
  }

  /// Magnitude response of [taps] at [hz] (for tests and tuning).
  static double gainAt(double hz) {
    var re = 0.0, im = 0.0;
    final w = 2 * math.pi * hz / inputRate;
    for (var k = 0; k < numTaps; k++) {
      re += taps[k] * math.cos(w * k);
      im -= taps[k] * math.sin(w * k);
    }
    return math.sqrt(re * re + im * im);
  }

  static Float64List _designTaps() {
    final fc = (passbandHz + stopbandHz) / 2 / inputRate; // cycles per sample
    const mid = (numTaps - 1) / 2;
    final h = Float64List(numTaps);
    final i0Beta = _besselI0(kaiserBeta);
    var sum = 0.0;
    for (var k = 0; k < numTaps; k++) {
      final t = k - mid;
      final sinc = t == 0 ? 2 * fc : math.sin(2 * math.pi * fc * t) / (math.pi * t);
      final r = t / mid;
      final window = _besselI0(kaiserBeta * math.sqrt(math.max(0, 1 - r * r))) / i0Beta;
      h[k] = sinc * window;
      sum += h[k];
    }
    for (var k = 0; k < numTaps; k++) {
      h[k] /= sum;
    }
    return h;
  }

  // Modified Bessel function of the first kind, order 0 (power series).
  static double _besselI0(double x) {
    var sum = 1.0, term = 1.0;
    final q = x * x / 4;
    for (var k = 1; k < 50; k++) {
      term *= q / (k * k);
      sum += term;
      if (term < sum * 1e-12) break;
    }
    return sum;
  }
}
