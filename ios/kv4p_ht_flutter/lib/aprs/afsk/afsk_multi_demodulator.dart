import 'dart:collection';
import 'dart:typed_data';
import 'afsk_constants.dart';
import 'afsk_demodulator.dart';

class _RecentPacket {
  final Uint8List data;

  /// Audio time (in samples) at which the packet was decoded
  final int timestamp;

  _RecentPacket({required this.data, required this.timestamp});
}

/// Runs demodulators for three audio tilts in parallel and merges their
/// output, suppressing the copy of a frame that more than one decodes:
///  - 0 dB: flat audio
///  - 6 dB: de-emphasis filter, for pre-emphasized audio (2200 Hz too strong)
///  - tilt: first-order pre-emphasis in front of the flat demodulator, for
///    de-emphasized audio (2200 Hz ~5 dB too weak). This is what a station
///    transmitting flat audio looks like after the SA818's RX de-emphasis;
///    without it the app decoded 0/5 such packets that direwolf decoded 4/5.
///
/// Ported from Afsk1200MultiDemodulator.java (Sivan Toledo, 2012); the tilt
/// path was added for the KV4P-HT RX chain.
class DualAfskDemodulator {
  late final AfskDemodulator _demod0dB;
  late final AfskDemodulator _demod6dB;
  late final AfskDemodulator _demodTilt;
  double _tiltPrev = 0;
  static const double _tiltCoeff = 0.9; // y = x - 0.9 x[n-1]: +4.9 dB at 2200 vs 1200 Hz
  final PacketHandler onPacket;

  final Queue<_RecentPacket> _recentPackets = Queue();
  static const int _maxRecentPackets = 10;
  static const int _duplicateWindowMs = 500;

  // Duplicate detection runs on audio time, not wall-clock time: PCM arrives
  // in bursts over BLE and files/tests run much faster than real time, so a
  // wall-clock window would drop distinct but identical frames (e.g. a
  // station retrying a message) that are seconds apart on air.
  final int _duplicateWindowSamples;
  int _sampleClock = 0;

  int _count0dB = 0;
  int _count6dB = 0;
  int _countBoth = 0;

  DualAfskDemodulator({
    int sampleRate = AfskConstants.sampleRate,
    required this.onPacket,
  }) : _duplicateWindowSamples = sampleRate * _duplicateWindowMs ~/ 1000 {
    _demod0dB = AfskDemodulator(
      sampleRate: sampleRate,
      emphasis: 0,
      onPacket: (packet) => _handlePacket(packet, 0),
    );
    _demod6dB = AfskDemodulator(
      sampleRate: sampleRate,
      emphasis: 6,
      onPacket: (packet) => _handlePacket(packet, 6),
    );
    _demodTilt = AfskDemodulator(
      sampleRate: sampleRate,
      emphasis: 0,
      onPacket: (packet) => _handlePacket(packet, -6),
    );
  }

  bool get dcd => _demod0dB.dcd || _demod6dB.dcd || _demodTilt.dcd;

  int get count0dB => _count0dB;
  int get count6dB => _count6dB;
  int get countBoth => _countBoth;
  int get totalCount => _count0dB + _count6dB + _countBoth;

  void addSamples(Float32List samples) {
    _demod0dB.addSamples(samples);
    _demod6dB.addSamples(samples);
    _demodTilt.addSamples(_tilt(samples));
    _sampleClock += samples.length;
  }

  void addSamplesInt16(Int16List samples) {
    _demod0dB.addSamplesInt16(samples);
    _demod6dB.addSamplesInt16(samples);
    final f = Float32List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      f[i] = samples[i] / 32768.0;
    }
    _demodTilt.addSamples(_tilt(f));
    _sampleClock += samples.length;
  }

  Float32List _tilt(Float32List x) {
    final y = Float32List(x.length);
    for (var i = 0; i < x.length; i++) {
      y[i] = (x[i] - _tiltCoeff * _tiltPrev) * 2.0;
      _tiltPrev = x[i];
    }
    return y;
  }

  void _handlePacket(Uint8List packet, int emphasis) {
    if (_isDuplicate(packet)) {
      _countBoth++;
      return;
    }

    _addToRecent(packet);

    if (emphasis == 0) {
      _count0dB++;
    } else {
      _count6dB++;
    }

    onPacket(packet);
  }

  bool _isDuplicate(Uint8List packet) {
    while (_recentPackets.isNotEmpty &&
        _sampleClock - _recentPackets.first.timestamp >
            _duplicateWindowSamples) {
      _recentPackets.removeFirst();
    }

    for (final recent in _recentPackets) {
      if (_packetsEqual(recent.data, packet)) {
        return true;
      }
    }

    return false;
  }

  void _addToRecent(Uint8List packet) {
    _recentPackets.addLast(_RecentPacket(
      data: Uint8List.fromList(packet),
      timestamp: _sampleClock,
    ));

    while (_recentPackets.length > _maxRecentPackets) {
      _recentPackets.removeFirst();
    }
  }

  static bool _packetsEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void reset() {
    _demod0dB.reset();
    _demod6dB.reset();
    _demodTilt.reset();
    _tiltPrev = 0;
    _recentPackets.clear();
    _sampleClock = 0;
  }

  void resetStats() {
    _count0dB = 0;
    _count6dB = 0;
    _countBoth = 0;
  }
}
