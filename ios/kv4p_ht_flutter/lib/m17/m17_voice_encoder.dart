import 'dart:typed_data';

import 'package:codec2_ffi/codec2_ffi.dart';
import 'package:kv4p_ht/m17/decimator.dart';
import 'package:kv4p_ht/m17/m17_agc.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';

/// Microphone PCM -> M17 stream payloads.
///
/// 16 kHz PCM16 (the app's recording format) is low-pass filtered and decimated to 8 kHz, levelled by
/// [M17Agc] (or scaled by a fixed [gain]) and cut into 40 ms blocks of 320 samples; each block becomes two
/// Codec2 3200 frames, i.e. one 16-byte payload for COMMAND_HOST_M17_VOICE. Use one encoder per
/// transmission (Codec2, the filter and the AGC carry state from frame to frame) and [dispose] it
/// afterwards.
class M17VoiceEncoder {
  /// Fixed gain instead of the AGC (null: AGC). Used by tests that compare with plain Codec2 output.
  final double? gain;
  final M17Agc? _agc;
  final Codec2 _codec;
  final Decimator16kTo8k _decimator = Decimator16kTo8k();
  final Float64List _raw = Float64List(M17Protocol.samplesPerPayload);
  final Int16List _block = Int16List(M17Protocol.samplesPerPayload);
  int _fill = 0;
  int? _carryByte;
  int _payloads = 0;

  /// [codec] defaults to a new Codec2 3200 instance, which this encoder then owns.
  M17VoiceEncoder({this.gain, Codec2? codec})
      : _agc = gain == null ? M17Agc() : null,
        _codec = codec ?? Codec2() {
    if (_codec.mode != Codec2Mode.mode3200 ||
        2 * _codec.samplesPerFrame != M17Protocol.samplesPerPayload ||
        2 * _codec.bytesPerFrame != M17Protocol.payloadBytes) {
      throw ArgumentError('M17 voice needs Codec2 3200 (160 samples / 8 bytes per frame)');
    }
  }

  /// Payloads produced so far (including a flushed last one).
  int get payloadsEncoded => _payloads;

  /// 8 kHz samples waiting for the next payload (0..319).
  int get pendingSamples => _fill;

  /// Feeds little-endian PCM16 bytes at 16 kHz, as delivered by the recorder. Chunks may have any length,
  /// including odd byte counts.
  List<Uint8List> addPcm16kBytes(Uint8List bytes) {
    if (bytes.isEmpty) return const [];
    var start = 0;
    final carry = _carryByte;
    final total = bytes.length + (carry == null ? 0 : 1);
    final samples = Int16List(total ~/ 2);
    var s = 0;
    if (carry != null) {
      samples[s++] = _toInt16(carry | (bytes[0] << 8));
      start = 1;
      _carryByte = null;
    }
    final bd = ByteData.sublistView(bytes);
    while (start + 1 < bytes.length) {
      samples[s++] = bd.getInt16(start, Endian.little);
      start += 2;
    }
    if (start < bytes.length) _carryByte = bytes[start];
    return addPcm16k(samples);
  }

  /// Feeds 16 kHz samples.
  List<Uint8List> addPcm16k(Int16List samples) => _addSamples(_decimator.process(samples));

  /// Feeds samples that are already at 8 kHz (no resampling; the AGC or [gain] still applies).
  List<Uint8List> addPcm8k(Int16List samples) {
    final asDouble = Float64List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      asDouble[i] = samples[i].toDouble();
    }
    return _addSamples(asDouble);
  }

  /// Ends the stream: pads the partial 40 ms block with silence and returns its payload, or null if no
  /// samples were pending.
  Uint8List? flush() {
    _carryByte = null;
    if (_fill == 0) return null;
    _raw.fillRange(_fill, _raw.length, 0);
    _fill = _raw.length;
    return _encodeBlock();
  }

  /// Releases the Codec2 instance.
  void dispose() => _codec.dispose();

  List<Uint8List> _addSamples(Float64List samples) {
    List<Uint8List>? out;
    for (var i = 0; i < samples.length; i++) {
      _raw[_fill++] = samples[i];
      if (_fill == _raw.length) {
        (out ??= <Uint8List>[]).add(_encodeBlock());
      }
    }
    return out ?? const [];
  }

  Uint8List _encodeBlock() {
    final n = _codec.samplesPerFrame;
    final agc = _agc;
    if (agc != null) {
      agc.process(Float64List.sublistView(_raw, 0, n), _block, 0);
      agc.process(Float64List.sublistView(_raw, n, 2 * n), _block, n);
    } else {
      for (var i = 0; i < _raw.length; i++) {
        final v = (_raw[i] * gain!).round();
        _block[i] = v > 32767 ? 32767 : (v < -32768 ? -32768 : v);
      }
    }
    final payload = Uint8List(M17Protocol.payloadBytes);
    _codec.encodeInto(Int16List.sublistView(_block, 0, n), payload, 0);
    _codec.encodeInto(Int16List.sublistView(_block, n, 2 * n), payload, _codec.bytesPerFrame);
    _fill = 0;
    _payloads++;
    return payload;
  }

  static int _toInt16(int v) => v >= 0x8000 ? v - 0x10000 : v;
}
