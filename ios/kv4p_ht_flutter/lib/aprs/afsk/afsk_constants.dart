import 'dart:math';

/// Constants for AFSK 1200 baud modem at 16kHz sample rate
class AfskConstants {
  AfskConstants._();

  // Audio parameters
  static const int sampleRate = 16000;
  static const int baudRate = 1200;

  // Bell 202 frequencies
  static const int markFreq = 1200; // Mark = 1 (no frequency change)
  static const int spaceFreq = 2200; // Space = 0 (frequency change)

  // Samples per bit (non-integer: 16000/1200 = 13.333...)
  // Handled via phase accumulator
  static const double samplesPerBit = 13.333333;
  static const int samplesPerBitInt = 13; // Floor for buffer sizing

  // Phase increments (radians per sample)
  static final double phaseIncMark = 2.0 * pi * markFreq / sampleRate;
  static final double phaseIncSpace = 2.0 * pi * spaceFreq / sampleRate;
  static final double phaseIncSymbol = 2.0 * pi * baudRate / sampleRate;

  // HDLC constants
  static const int hdlcFlag = 0x7E;
  static const int hdlcControlUI = 0x03; // Unnumbered Information
  static const int hdlcPidNoL3 = 0xF0; // No Layer 3

  // TX timing (in flag bytes)
  static const int defaultTxDelayFlags = 25; // ~167ms at 1200 baud
  static const int defaultTxTailFlags = 2;

  // Bit stuffing threshold
  static const int stuffThreshold = 5; // Insert 0 after 5 consecutive 1s

  // Maximum packet sizes
  static const int maxCallsignLength = 6;
  static const int maxPathLength = 8; // Maximum digipeaters
  static const int maxPayloadLength = 256;
  static const int maxPacketLength = 330; // Reasonable upper bound

  // CRC
  static const int crcInit = 0xFFFF;
  static const int crcCorrect = 0xF0B8; // Expected CRC after validation
}
