/// Codec2 speech codec through dart:ffi.
///
/// The C sources are vendored in third_party/codec2 (codec2 1.2, LGPL-2.1) and compiled by the
/// package's build hook, so there is no CocoaPods or Gradle setup: `flutter build ios` embeds the
/// library and `flutter test` builds it for the host.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/codec2_bindings.dart' as c;

/// Codec2 modes (values of the CODEC2_MODE_* constants in codec2.h).
enum Codec2Mode {
  mode3200(0),
  mode2400(1),
  mode1600(2),
  mode1400(3),
  mode1300(4),
  mode1200(5),
  mode700C(8);

  final int value;
  const Codec2Mode(this.value);
}

/// One Codec2 encoder/decoder instance (`struct CODEC2`).
///
/// It keeps state between frames, so use one instance per audio stream and feed it consecutive frames.
/// Call [dispose] when done; the native memory is also released if the object is garbage collected.
class Codec2 {
  final Codec2Mode mode;

  /// Samples per frame at 8 kHz (160 = 20 ms for 3200).
  final int samplesPerFrame;

  /// Encoded bytes per frame (8 for 3200).
  final int bytesPerFrame;

  final _Native _native;
  final Int16List _pcm;
  final Uint8List _bits;
  bool _disposed = false;

  static final Finalizer<_Native> _finalizer = Finalizer((n) => n.free());

  Codec2._(this.mode, this._native, this.samplesPerFrame, this.bytesPerFrame)
      : _pcm = _native.pcm.asTypedList(samplesPerFrame),
        _bits = _native.bits.asTypedList(bytesPerFrame) {
    _finalizer.attach(this, _native, detach: this);
  }

  factory Codec2([Codec2Mode mode = Codec2Mode.mode3200]) {
    final state = c.codec2Create(mode.value);
    if (state == nullptr) {
      throw UnsupportedError('Codec2 mode ${mode.name} is not available');
    }
    final samples = c.codec2SamplesPerFrame(state);
    final bytes = c.codec2BytesPerFrame(state);
    final native = _Native(state, malloc<Int16>(samples), malloc<Uint8>(bytes));
    return Codec2._(mode, native, samples, bytes);
  }

  bool get isDisposed => _disposed;

  /// Encodes one frame of exactly [samplesPerFrame] 8 kHz samples into [bytesPerFrame] bytes.
  Uint8List encode(Int16List speech) {
    final out = Uint8List(bytesPerFrame);
    encodeInto(speech, out);
    return out;
  }

  /// Like [encode], but writes the frame into [out] at [offset].
  void encodeInto(Int16List speech, Uint8List out, [int offset = 0]) {
    _checkUsable();
    if (speech.length != samplesPerFrame) {
      throw ArgumentError.value(speech.length, 'speech.length', 'must be $samplesPerFrame samples');
    }
    RangeError.checkValidRange(offset, offset + bytesPerFrame, out.length);
    _pcm.setAll(0, speech);
    c.codec2Encode(_native.state, _native.bits, _native.pcm);
    out.setRange(offset, offset + bytesPerFrame, _bits);
  }

  /// Decodes one frame of [bytesPerFrame] bytes into [samplesPerFrame] 8 kHz samples.
  Int16List decode(Uint8List bits) {
    _checkUsable();
    if (bits.length != bytesPerFrame) {
      throw ArgumentError.value(bits.length, 'bits.length', 'must be $bytesPerFrame bytes');
    }
    _bits.setAll(0, bits);
    c.codec2Decode(_native.state, _native.pcm, _native.bits);
    return Int16List.fromList(_pcm);
  }

  /// Releases the native state. The instance cannot be used afterwards.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    _native.free();
  }

  void _checkUsable() {
    if (_disposed) throw StateError('Codec2 instance was disposed');
  }
}

class _Native {
  final Pointer<c.Codec2State> state;
  final Pointer<Int16> pcm;
  final Pointer<Uint8> bits;
  bool _freed = false;

  _Native(this.state, this.pcm, this.bits);

  void free() {
    if (_freed) return;
    _freed = true;
    c.codec2Destroy(state);
    malloc.free(pcm);
    malloc.free(bits);
  }
}
