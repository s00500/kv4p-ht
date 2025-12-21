/// Pre-computed FIR filter coefficients for AFSK 1200 demodulation at 16kHz
/// Ported from Afsk1200Filters.java (Sivan Toledo, 2012)
///
/// Index 3 in the Java arrays corresponds to 16kHz sample rate
class AfskFilters {
  AfskFilters._();

  /// Bit period in samples for 16kHz (floor of 16000/1200)
  static const int bitPeriod = 13;

  // ============================================================
  // Time domain filters with 6dB de-emphasis (for pre-emphasized audio)
  // ============================================================

  /// 13-tap FIR filter for 6dB de-emphasis at 16kHz
  static const List<double> timeDomainFilter6dB_13 = [
    -4.165569e-002,
    -8.654256e-002,
    -9.469657e-002,
    -5.238007e-002,
    2.472920e-002,
    9.802254e-002,
    1.279778e-001,
    9.802254e-002,
    2.472920e-002,
    -5.238007e-002,
    -9.469657e-002,
    -8.654256e-002,
    -4.165569e-002,
  ];

  /// 26-tap FIR filter for 6dB de-emphasis at 16kHz (more selective)
  static const List<double> timeDomainFilter6dB_26 = [
    -1.279020e-002,
    -1.401851e-002,
    3.287701e-003,
    3.091304e-002,
    4.859587e-002,
    3.723111e-002,
    -5.806838e-003,
    -6.065027e-002,
    -9.437141e-002,
    -8.135381e-002,
    -2.153914e-002,
    5.640279e-002,
    1.105078e-001,
    1.105078e-001,
    5.640279e-002,
    -2.153914e-002,
    -8.135381e-002,
    -9.437141e-002,
    -6.065027e-002,
    -5.806838e-003,
    3.723111e-002,
    4.859587e-002,
    3.091304e-002,
    3.287701e-003,
    -1.401851e-002,
    -1.279020e-002,
  ];

  // ============================================================
  // Time domain filters with 0dB (no de-emphasis, flat/discriminator audio)
  // ============================================================

  /// 13-tap FIR filter for 0dB (no de-emphasis) at 16kHz
  static const List<double> timeDomainFilter0dB_13 = [
    -6.883035e-002,
    -1.183793e-001,
    -1.202390e-001,
    -6.050761e-002,
    3.973044e-002,
    1.327173e-001,
    1.703936e-001,
    1.327173e-001,
    3.973044e-002,
    -6.050761e-002,
    -1.202390e-001,
    -1.183793e-001,
    -6.883035e-002,
  ];

  /// 26-tap FIR filter for 0dB (no de-emphasis) at 16kHz
  static const List<double> timeDomainFilter0dB_26 = [
    -1.236077e-003,
    2.548709e-003,
    2.082463e-002,
    4.296432e-002,
    4.876612e-002,
    2.229715e-002,
    -3.371153e-002,
    -9.400324e-002,
    -1.225961e-001,
    -9.462111e-002,
    -1.448180e-002,
    8.254569e-002,
    1.481262e-001,
    1.481262e-001,
    8.254569e-002,
    -1.448180e-002,
    -9.462111e-002,
    -1.225961e-001,
    -9.400324e-002,
    -3.371153e-002,
    2.229715e-002,
    4.876612e-002,
    4.296432e-002,
    2.082463e-002,
    2.548709e-003,
    -1.236077e-003,
  ];

  // ============================================================
  // Correlation difference lowpass filters
  // ============================================================

  /// 13-tap correlation difference filter for 16kHz (first variant)
  static const List<double> corrDiffFilter_13 = [
    1.649749e-003,
    8.019771e-003,
    2.951243e-002,
    7.118514e-002,
    1.247140e-001,
    1.705763e-001,
    1.886853e-001,
    1.705763e-001,
    1.247140e-001,
    7.118514e-002,
    2.951243e-002,
    8.019771e-003,
    1.649749e-003,
  ];

  /// 26-tap correlation difference filter for 16kHz (second variant)
  static const List<double> corrDiffFilter_26 = [
    -7.776167e-004,
    -1.982913e-003,
    -4.025207e-003,
    -6.651467e-003,
    -8.336999e-003,
    -6.445344e-003,
    1.958825e-003,
    1.888766e-002,
    4.426837e-002,
    7.535189e-002,
    1.070253e-001,
    1.330266e-001,
    1.477009e-001,
    1.477009e-001,
    1.330266e-001,
    1.070253e-001,
    7.535189e-002,
    4.426837e-002,
    1.888766e-002,
    1.958825e-003,
    -6.445344e-003,
    -8.336999e-003,
    -6.651467e-003,
    -4.025207e-003,
    -1.982913e-003,
    -7.776167e-004,
  ];

  // ============================================================
  // Default filter selection (13-tap for lower latency)
  // ============================================================

  /// Default time domain filter with 6dB de-emphasis
  static const List<double> defaultTimeDomainFilter6dB = timeDomainFilter6dB_13;

  /// Default time domain filter with 0dB (no de-emphasis)
  static const List<double> defaultTimeDomainFilter0dB = timeDomainFilter0dB_13;

  /// Default correlation difference filter
  static const List<double> defaultCorrDiffFilter = corrDiffFilter_13;
}
