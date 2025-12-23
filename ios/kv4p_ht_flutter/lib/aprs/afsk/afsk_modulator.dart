import 'dart:math';
import 'dart:typed_data';
import 'afsk_constants.dart';

/// AFSK 1200 baud modulator for AX.25 packet transmission
/// Ported from Afsk1200Modulator.java (Sivan Toledo, 2012)
///
/// Generates Bell 202 AFSK audio:
/// - Mark (1): 1200 Hz (no frequency change)
/// - Space (0): 2200 Hz (frequency change)
class AfskModulator {
  // Phase increments (radians per sample)
  final double _phaseIncMark;
  final double _phaseIncSpace;
  final double _phaseIncSymbol;

  // TX state machine
  _TxState _state = _TxState.idle;
  Uint8List? _txBytes;
  int _txIndex = 0;
  int _txDelay = 30; // TX delay in 10ms units (~300ms preamble)
  int _txTail = 4; // Number of flag bytes for trailer (~27ms at 1200 baud)

  // Phase accumulators
  double _symbolPhase = 0.0;
  double _ddsPhase = 0.0;

  // Symbol tracking for NRZI encoding
  int _lastSymbol = 0;
  int _stuffCount = 0;

  // Sample buffer (reused for efficiency)
  Float32List? _sampleBuffer;

  // Use 48kHz to match Android app - gives smoother sine waves for Opus encoding
  // At 48kHz: 1200Hz = 40 samples/cycle, 2200Hz = 21.8 samples/cycle (much better than 16kHz)
  static const int _sampleRate = 48000;

  /// Create modulator at 48kHz sample rate (matching Android app)
  AfskModulator()
      : _phaseIncMark = 2.0 * pi * AfskConstants.markFreq / _sampleRate,
        _phaseIncSpace = 2.0 * pi * AfskConstants.spaceFreq / _sampleRate,
        _phaseIncSymbol = 2.0 * pi * AfskConstants.baudRate / _sampleRate;

  /// Get the sample rate used by this modulator
  int get sampleRate => _sampleRate;

  /// Set TX delay in units of 10ms
  /// Default is 25 (250ms preamble)
  set txDelay(int delay) => _txDelay = delay;

  /// Set TX tail in number of flag bytes
  /// Default is 2
  set txTail(int tail) => _txTail = tail;

  /// Check if modulator is idle (ready for new packet)
  bool get isIdle => _state == _TxState.idle;

  /// Check if modulator is busy transmitting
  bool get isBusy => _state != _TxState.idle;

  /// Prepare to transmit a packet (includes CRC bytes)
  /// Returns false if modulator is busy
  bool prepareToTransmit(Uint8List packetWithCrc) {
    if (_state != _TxState.idle) {
      return false;
    }

    _txBytes = packetWithCrc;
    _state = _TxState.preamble;
    // Number of flag bytes to transmit: delay_ms / ms_per_flag
    // ms_per_flag = 8 bits / 1200 baud * 1000 = 6.67ms
    _txIndex = ((_txDelay * 10) / (8.0 / 1.2)).ceil();
    if (_txIndex < 1) _txIndex = 1;

    _symbolPhase = 0.0;
    _ddsPhase = 0.0;
    _lastSymbol = 0;
    _stuffCount = 0;

    return true;
  }

  /// Prepare to transmit flags only (for TX tuning)
  bool prepareToTransmitFlags(double seconds) {
    if (_state != _TxState.idle) {
      return false;
    }

    _txBytes = null;
    _state = _TxState.preamble;
    _txIndex = (seconds / (8.0 / 1200.0)).ceil();

    _symbolPhase = 0.0;
    _ddsPhase = 0.0;
    _lastSymbol = 0;

    return true;
  }

  /// Get/create the sample buffer
  /// Buffer is sized for worst case: 10 symbols per byte at sample rate
  Float32List get sampleBuffer {
    _sampleBuffer ??= Float32List(
      ((10.0 / 1200.0) * _sampleRate).ceil() + 1,
    );
    return _sampleBuffer!;
  }

  /// Generate next chunk of samples
  /// Returns number of samples written to buffer, 0 if complete
  int generateSamples() {
    final buffer = sampleBuffer;

    switch (_state) {
      case _TxState.idle:
        return 0;

      case _TxState.preamble:
        final count = _byteToSymbols(AfskConstants.hdlcFlag, false, buffer);
        _txIndex--;
        if (_txIndex == 0) {
          _state = _TxState.data;
          _txIndex = 0;
          _stuffCount = 0;
        }
        return count;

      case _TxState.data:
        if (_txBytes == null) {
          // Just transmitting flags
          _state = _TxState.idle;
          return 0;
        }

        final count = _byteToSymbols(_txBytes![_txIndex], true, buffer);
        _txIndex++;

        if (_txIndex == _txBytes!.length) {
          _state = _TxState.trailer;
          _txIndex = _txTail > 0 ? _txTail : 2;
        }
        return count;

      case _TxState.trailer:
        final count = _byteToSymbols(AfskConstants.hdlcFlag, false, buffer);
        _txIndex--;
        if (_txIndex == 0) {
          _state = _TxState.idle;
        }
        return count;
    }
  }

  /// Generate all samples for current packet
  /// Returns complete Float32List of audio samples
  Float32List generateAllSamples() {
    final chunks = <Float32List>[];
    int totalSamples = 0;

    while (_state != _TxState.idle) {
      final count = generateSamples();
      if (count > 0) {
        chunks.add(Float32List.fromList(sampleBuffer.sublist(0, count)));
        totalSamples += count;
      }
    }

    // Concatenate all chunks
    final result = Float32List(totalSamples);
    int offset = 0;
    for (final chunk in chunks) {
      result.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }

    return result;
  }

  /// Convert a byte to symbols and generate samples
  /// Returns number of samples generated
  int _byteToSymbols(int byte, bool stuff, Float32List buffer) {
    int position = 0;
    int bits = byte;

    for (int i = 0; i < 8; i++) {
      final bit = bits & 1;
      bits >>= 1;

      int symbol;
      if (bit == 0) {
        // Zero bit: switch frequency (NRZI)
        symbol = (_lastSymbol == 0) ? 1 : 0;
        position += _generateSymbolSamples(symbol, buffer, position);
        if (stuff) _stuffCount = 0;
        _lastSymbol = symbol;
      } else {
        // One bit: maintain frequency (NRZI)
        symbol = _lastSymbol;
        position += _generateSymbolSamples(symbol, buffer, position);
        if (stuff) _stuffCount++;
        _lastSymbol = symbol;

        // Bit stuffing: insert zero after 5 consecutive ones
        if (stuff && _stuffCount == 5) {
          symbol = (_lastSymbol == 0) ? 1 : 0;
          position += _generateSymbolSamples(symbol, buffer, position);
          _stuffCount = 0;
          _lastSymbol = symbol;
        }
      }
    }

    return position;
  }

  // Audio amplitude (0.0 to 1.0) - reduced from 1.0 to avoid clipping
  static const double _amplitude = 0.7;

  /// Generate samples for one symbol
  /// Returns number of samples generated
  int _generateSymbolSamples(int symbol, Float32List buffer, int position) {
    int count = 0;
    final phaseInc = (symbol == 0) ? _phaseIncMark : _phaseIncSpace;

    while (_symbolPhase < 2.0 * pi) {
      buffer[position + count] = sin(_ddsPhase) * _amplitude;
      _ddsPhase += phaseInc;
      _symbolPhase += _phaseIncSymbol;

      if (_ddsPhase > 2.0 * pi) {
        _ddsPhase -= 2.0 * pi;
      }

      count++;
    }

    _symbolPhase -= 2.0 * pi;
    return count;
  }

  /// Reset modulator to idle state
  void reset() {
    _state = _TxState.idle;
    _txBytes = null;
    _txIndex = 0;
    _symbolPhase = 0.0;
    _ddsPhase = 0.0;
    _lastSymbol = 0;
    _stuffCount = 0;
  }
}

enum _TxState {
  idle,
  preamble,
  data,
  trailer,
}
