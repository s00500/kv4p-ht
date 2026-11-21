import 'dart:math';
import 'dart:typed_data';
import 'afsk_constants.dart';
import 'afsk_filters.dart';

/// Callback for received packets
typedef PacketHandler = void Function(Uint8List packet);

/// AFSK 1200 baud demodulator for AX.25 packet reception
/// Ported from Afsk1200Demodulator.java (Sivan Toledo, 2012)
///
/// Uses correlation-based detection with FIR filtering
class AfskDemodulator {
  final int _emphasis; // 0 or 6 dB de-emphasis
  final PacketHandler? onPacket;

  // Phase increments
  final double _phaseIncMark;
  final double _phaseIncSpace;

  // Filter coefficients
  final List<double> _tdFilter; // Time domain filter
  final List<double> _cdFilter; // Correlation difference filter

  // Circular buffers
  late final Float32List _u1; // Input samples
  late final Float32List _x; // Filtered samples
  late final Float32List _c0Real; // Mark correlation real
  late final Float32List _c0Imag; // Mark correlation imaginary
  late final Float32List _c1Real; // Space correlation real
  late final Float32List _c1Imag; // Space correlation imaginary
  late final Float32List _diff; // Correlation difference

  // Buffer indices (circular)
  int _jTd = 0; // Time domain index
  int _jCd = 0; // Correlation diff index
  int _jCorr = 0; // Correlation index

  // Phase accumulators
  double _phaseF0 = 0.0;
  double _phaseF1 = 0.0;

  // Running sample counter
  int _t = 0;
  int _lastTransition = 0;

  // Previous filtered difference (for zero-crossing detection)
  double _prevFdiff = 0.0;

  // Bit assembly
  int _data = 0;
  int _bitcount = 0;

  // State machine
  _DemodState _state = _DemodState.waiting;

  // Flag detection
  int _flagCount = 0;
  bool _flagSeparatorSeen = false;

  // Current packet being assembled
  _PacketBuilder? _packet;

  // Data carrier detect
  bool _dcd = false;

  // Samples per bit (for bit timing)
  final double _samplesPerBit;
  final int _samplesPerBitInt;

  /// Create demodulator with given parameters
  /// [emphasis] should be 0 or 6 for de-emphasis in dB
  /// [tdFilter] / [cdFilter] override the default filter coefficients
  AfskDemodulator({
    int sampleRate = AfskConstants.sampleRate,
    int emphasis = 6,
    this.onPacket,
    List<double>? tdFilter,
    List<double>? cdFilter,
  })  : _emphasis = emphasis,
        _phaseIncMark = 2.0 * pi * AfskConstants.markFreq / sampleRate,
        _phaseIncSpace = 2.0 * pi * AfskConstants.spaceFreq / sampleRate,
        _samplesPerBit = sampleRate / AfskConstants.baudRate,
        _samplesPerBitInt = (sampleRate / AfskConstants.baudRate).floor(),
        _tdFilter = tdFilter ??
            (emphasis == 6
                ? AfskFilters.defaultTimeDomainFilter6dB
                : AfskFilters.defaultTimeDomainFilter0dB),
        _cdFilter = cdFilter ?? AfskFilters.defaultCorrDiffFilter {
    // Initialize circular buffers
    _u1 = Float32List(_tdFilter.length);
    _x = Float32List(_tdFilter.length);
    _c0Real = Float32List(_samplesPerBitInt);
    _c0Imag = Float32List(_samplesPerBitInt);
    _c1Real = Float32List(_samplesPerBitInt);
    _c1Imag = Float32List(_samplesPerBitInt);
    _diff = Float32List(_cdFilter.length);
  }

  /// Data carrier detect status
  bool get dcd => _dcd;

  /// Emphasis level (0 or 6 dB)
  int get emphasis => _emphasis;

  /// Process audio samples (Float32 format, -1.0 to 1.0)
  void addSamples(Float32List samples) {
    for (int i = 0; i < samples.length; i++) {
      _processSample(samples[i]);
    }
  }

  /// Process audio samples (Int16 format)
  void addSamplesInt16(Int16List samples) {
    for (int i = 0; i < samples.length; i++) {
      _processSample(samples[i] / 32768.0);
    }
  }

  /// Process a single sample
  void _processSample(double sample) {
    // Store in input buffer
    _u1[_jTd] = sample;

    // Apply time-domain FIR filter
    _x[_jTd] = _filter(_u1, _jTd, _tdFilter);

    // Compute correlations with mark and space frequencies
    final cosF0 = cos(_phaseF0);
    final sinF0 = sin(_phaseF0);
    final cosF1 = cos(_phaseF1);
    final sinF1 = sin(_phaseF1);

    _c0Real[_jCorr] = _x[_jTd] * cosF0;
    _c0Imag[_jCorr] = _x[_jTd] * sinF0;
    _c1Real[_jCorr] = _x[_jTd] * cosF1;
    _c1Imag[_jCorr] = _x[_jTd] * sinF1;

    // Update phases
    _phaseF0 += _phaseIncMark;
    if (_phaseF0 > 2.0 * pi) _phaseF0 -= 2.0 * pi;
    _phaseF1 += _phaseIncSpace;
    if (_phaseF1 > 2.0 * pi) _phaseF1 -= 2.0 * pi;

    // Compute correlation magnitudes
    final c0r = _sum(_c0Real, _jCorr);
    final c0i = _sum(_c0Imag, _jCorr);
    final c0 = sqrt(c0r * c0r + c0i * c0i);

    final c1r = _sum(_c1Real, _jCorr);
    final c1i = _sum(_c1Imag, _jCorr);
    final c1 = sqrt(c1r * c1r + c1i * c1i);

    // Correlation difference
    _diff[_jCd] = c0 - c1;

    // Apply lowpass filter to difference
    final fdiff = _filter(_diff, _jCd, _cdFilter);

    // Zero-crossing detection (bit edge)
    if (_prevFdiff * fdiff < 0 || _prevFdiff == 0) {
      _handleTransition(fdiff);
    }

    _prevFdiff = fdiff;
    _t++;

    // Advance circular indices
    _jTd = (_jTd + 1) % _tdFilter.length;
    _jCd = (_jCd + 1) % _cdFilter.length;
    _jCorr = (_jCorr + 1) % _samplesPerBitInt;
  }

  /// Handle a detected bit transition
  void _handleTransition(double fdiff) {
    final period = _t - _lastTransition;
    _lastTransition = _t;

    // Determine number of bits from period
    final bits = (period / _samplesPerBit).round();

    if (bits == 0 || bits > 7) {
      // Invalid - reset
      _state = _DemodState.waiting;
      _dcd = false;
      _flagCount = 0;
      return;
    }

    if (bits == 7) {
      // HDLC flag (0x7E = 01111110)
      _flagCount++;
      _flagSeparatorSeen = false;
      _data = 0;
      _bitcount = 0;

      switch (_state) {
        case _DemodState.waiting:
          _state = _DemodState.justSeenFlag;
          _dcd = true;
          break;
        case _DemodState.justSeenFlag:
          // Another flag, stay in state
          break;
        case _DemodState.decoding:
          // End of packet
          if (_packet != null && _packet!.terminate()) {
            final bytes = _packet!.bytesWithoutCrc;
            if (bytes != null && onPacket != null) {
              onPacket!(bytes);
            }
          }
          _packet = null;
          _state = _DemodState.justSeenFlag;
          break;
      }
    } else {
      // Data bits
      switch (_state) {
        case _DemodState.waiting:
          break;
        case _DemodState.justSeenFlag:
          _state = _DemodState.decoding;
          break;
        case _DemodState.decoding:
          break;
      }

      if (_state == _DemodState.decoding) {
        if (bits != 1) {
          _flagCount = 0;
        } else {
          if (_flagCount > 0 && !_flagSeparatorSeen) {
            _flagSeparatorSeen = true;
          } else {
            _flagCount = 0;
          }
        }

        // Process the bits
        // bits-1 ones followed by a zero (NRZI)
        for (int k = 0; k < bits - 1; k++) {
          _bitcount++;
          _data >>= 1;
          _data |= 0x80; // Add a 1 bit

          if (_bitcount == 8) {
            _addByteToPacket(_data);
            _data = 0;
            _bitcount = 0;
          }
        }

        // The zero bit (unless it's stuffing after 5 ones)
        if (bits - 1 != 5) {
          _bitcount++;
          _data >>= 1; // Add a 0 bit (high bit stays 0)

          if (_bitcount == 8) {
            _addByteToPacket(_data);
            _data = 0;
            _bitcount = 0;
          }
        }
      }
    }
  }

  /// Add a decoded byte to the current packet
  void _addByteToPacket(int byte) {
    _packet ??= _PacketBuilder();
    if (!_packet!.addByte(byte)) {
      // Packet error
      _state = _DemodState.waiting;
      _dcd = false;
    }
  }

  /// FIR filter implementation
  double _filter(Float32List buffer, int index, List<double> coeffs) {
    double sum = 0.0;
    int j = index;
    for (int i = 0; i < coeffs.length; i++) {
      sum += buffer[j] * coeffs[i];
      j--;
      if (j < 0) j = buffer.length - 1;
    }
    return sum;
  }

  /// Sum of circular buffer
  double _sum(Float32List buffer, int index) {
    double sum = 0.0;
    int j = index;
    for (int i = 0; i < buffer.length; i++) {
      sum += buffer[j];
      j--;
      if (j < 0) j = buffer.length - 1;
    }
    return sum;
  }

  /// Reset demodulator state
  void reset() {
    _state = _DemodState.waiting;
    _dcd = false;
    _data = 0;
    _bitcount = 0;
    _flagCount = 0;
    _flagSeparatorSeen = false;
    _packet = null;
    _t = 0;
    _lastTransition = 0;
    _prevFdiff = 0.0;
    _phaseF0 = 0.0;
    _phaseF1 = 0.0;
    _jTd = 0;
    _jCd = 0;
    _jCorr = 0;

    // Clear buffers
    _u1.fillRange(0, _u1.length, 0.0);
    _x.fillRange(0, _x.length, 0.0);
    _c0Real.fillRange(0, _c0Real.length, 0.0);
    _c0Imag.fillRange(0, _c0Imag.length, 0.0);
    _c1Real.fillRange(0, _c1Real.length, 0.0);
    _c1Imag.fillRange(0, _c1Imag.length, 0.0);
    _diff.fillRange(0, _diff.length, 0.0);
  }
}

enum _DemodState {
  waiting,
  justSeenFlag,
  decoding,
}

/// Helper class to build packets during demodulation
class _PacketBuilder {
  static const int _maxFrameSize = 330;
  static const int _crcCorrect = 0xF0B8;

  final Uint8List _buffer = Uint8List(_maxFrameSize);
  int _size = 0;
  int _crc = 0xFFFF;

  static const List<int> _crcTable = [
    0x0000, 0x1189, 0x2312, 0x329b, 0x4624, 0x57ad, 0x6536, 0x74bf,
    0x8c48, 0x9dc1, 0xaf5a, 0xbed3, 0xca6c, 0xdbe5, 0xe97e, 0xf8f7,
    0x1081, 0x0108, 0x3393, 0x221a, 0x56a5, 0x472c, 0x75b7, 0x643e,
    0x9cc9, 0x8d40, 0xbfdb, 0xae52, 0xdaed, 0xcb64, 0xf9ff, 0xe876,
    0x2102, 0x308b, 0x0210, 0x1399, 0x6726, 0x76af, 0x4434, 0x55bd,
    0xad4a, 0xbcc3, 0x8e58, 0x9fd1, 0xeb6e, 0xfae7, 0xc87c, 0xd9f5,
    0x3183, 0x200a, 0x1291, 0x0318, 0x77a7, 0x662e, 0x54b5, 0x453c,
    0xbdcb, 0xac42, 0x9ed9, 0x8f50, 0xfbef, 0xea66, 0xd8fd, 0xc974,
    0x4204, 0x538d, 0x6116, 0x709f, 0x0420, 0x15a9, 0x2732, 0x36bb,
    0xce4c, 0xdfc5, 0xed5e, 0xfcd7, 0x8868, 0x99e1, 0xab7a, 0xbaf3,
    0x5285, 0x430c, 0x7197, 0x601e, 0x14a1, 0x0528, 0x37b3, 0x263a,
    0xdecd, 0xcf44, 0xfddf, 0xec56, 0x98e9, 0x8960, 0xbbfb, 0xaa72,
    0x6306, 0x728f, 0x4014, 0x519d, 0x2522, 0x34ab, 0x0630, 0x17b9,
    0xef4e, 0xfec7, 0xcc5c, 0xddd5, 0xa96a, 0xb8e3, 0x8a78, 0x9bf1,
    0x7387, 0x620e, 0x5095, 0x411c, 0x35a3, 0x242a, 0x16b1, 0x0738,
    0xffcf, 0xee46, 0xdcdd, 0xcd54, 0xb9eb, 0xa862, 0x9af9, 0x8b70,
    0x8408, 0x9581, 0xa71a, 0xb693, 0xc22c, 0xd3a5, 0xe13e, 0xf0b7,
    0x0840, 0x19c9, 0x2b52, 0x3adb, 0x4e64, 0x5fed, 0x6d76, 0x7cff,
    0x9489, 0x8500, 0xb79b, 0xa612, 0xd2ad, 0xc324, 0xf1bf, 0xe036,
    0x18c1, 0x0948, 0x3bd3, 0x2a5a, 0x5ee5, 0x4f6c, 0x7df7, 0x6c7e,
    0xa50a, 0xb483, 0x8618, 0x9791, 0xe32e, 0xf2a7, 0xc03c, 0xd1b5,
    0x2942, 0x38cb, 0x0a50, 0x1bd9, 0x6f66, 0x7eef, 0x4c74, 0x5dfd,
    0xb58b, 0xa402, 0x9699, 0x8710, 0xf3af, 0xe226, 0xd0bd, 0xc134,
    0x39c3, 0x284a, 0x1ad1, 0x0b58, 0x7fe7, 0x6e6e, 0x5cf5, 0x4d7c,
    0xc60c, 0xd785, 0xe51e, 0xf497, 0x8028, 0x91a1, 0xa33a, 0xb2b3,
    0x4a44, 0x5bcd, 0x6956, 0x78df, 0x0c60, 0x1de9, 0x2f72, 0x3efb,
    0xd68d, 0xc704, 0xf59f, 0xe416, 0x90a9, 0x8120, 0xb3bb, 0xa232,
    0x5ac5, 0x4b4c, 0x79d7, 0x685e, 0x1ce1, 0x0d68, 0x3ff3, 0x2e7a,
    0xe70e, 0xf687, 0xc41c, 0xd595, 0xa12a, 0xb0a3, 0x8238, 0x93b1,
    0x6b46, 0x7acf, 0x4854, 0x59dd, 0x2d62, 0x3ceb, 0x0e70, 0x1ff9,
    0xf78f, 0xe606, 0xd49d, 0xc514, 0xb1ab, 0xa022, 0x92b9, 0x8330,
    0x7bc7, 0x6a4e, 0x58d5, 0x495c, 0x3de3, 0x2c6a, 0x1ef1, 0x0f78,
  ];

  bool addByte(int byte) {
    if (_size >= _maxFrameSize) return false;
    _buffer[_size++] = byte;
    _crc = (_crc >> 8) ^ _crcTable[(_crc ^ byte) & 0xFF];
    return true;
  }

  bool terminate() {
    // CRC should equal correct value after processing all bytes including FCS
    return _size >= 18 && _crc == _crcCorrect;
  }

  Uint8List? get bytesWithoutCrc {
    if (_size < 2) return null;
    return Uint8List.fromList(_buffer.sublist(0, _size - 2));
  }
}
