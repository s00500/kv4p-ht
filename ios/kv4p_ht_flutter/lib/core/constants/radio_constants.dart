/// Radio constants for KV4P-HT
/// Based on Android app settings and SA818 radio module specs
class RadioConstants {
  RadioConstants._();

  /// Settings keys for persistence
  static const String keyLastFrequency = 'lastFrequency';
  static const String keyLastTxTone = 'lastTxTone';
  static const String keyLastRxTone = 'lastRxTone';

  /// VHF frequency range (MHz)
  static const double vhfMinFreq = 134.0;
  static const double vhfMaxFreq = 174.0;

  /// UHF frequency range (MHz)
  static const double uhfMinFreq = 400.0;
  static const double uhfMaxFreq = 480.0;

  /// Default frequency (MHz)
  static const double defaultFrequency = 146.52;

  /// Standard repeater offsets (kHz)
  static const List<int> standardOffsets = [0, 600, 5000];

  /// Squelch levels (0-8)
  static const int minSquelch = 0;
  static const int maxSquelch = 8;
  static const int defaultSquelch = 4;

  /// Bandwidth options
  static const int narrowBandwidth = 0; // 12.5 kHz
  static const int wideBandwidth = 1; // 25 kHz
}

/// Frequency offset direction
enum OffsetDirection {
  none(0),
  down(1),
  up(2);

  final int value;
  const OffsetDirection(this.value);

  static OffsetDirection fromValue(int value) {
    for (final dir in OffsetDirection.values) {
      if (dir.value == value) return dir;
    }
    return OffsetDirection.none;
  }
}

/// CTCSS (PL) Tone codes
/// Index corresponds to tone code sent to radio
class CtcssTones {
  CtcssTones._();

  static const List<String> tones = [
    'None',
    '67.0',
    '71.9',
    '74.4',
    '77.0',
    '79.7',
    '82.5',
    '85.4',
    '88.5',
    '91.5',
    '94.8',
    '97.4',
    '100.0',
    '103.5',
    '107.2',
    '110.9',
    '114.8',
    '118.8',
    '123.0',
    '127.3',
    '131.8',
    '136.5',
    '141.3',
    '146.2',
    '151.4',
    '156.7',
    '162.2',
    '167.9',
    '173.8',
    '179.9',
    '186.2',
    '192.8',
    '203.5',
    '210.7',
    '218.1',
    '225.7',
    '233.6',
    '241.8',
    '250.3',
  ];

  static int indexFromTone(String tone) {
    final idx = tones.indexOf(tone);
    return idx >= 0 ? idx : 0;
  }

  static String toneFromIndex(int index) {
    if (index >= 0 && index < tones.length) {
      return tones[index];
    }
    return 'None';
  }
}
