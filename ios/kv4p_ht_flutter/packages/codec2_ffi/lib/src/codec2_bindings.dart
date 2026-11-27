// dart:ffi bindings for the parts of codec2.h the app uses. The native library is built by
// hook/build.dart from third_party/codec2 and registered under this file's asset id.
@DefaultAsset('package:codec2_ffi/src/codec2_bindings.dart')
library;

import 'dart:ffi';

/// Opaque `struct CODEC2`.
final class Codec2State extends Opaque {}

/// `struct CODEC2 *codec2_create(int mode)`; null if the mode is not compiled in.
@Native<Pointer<Codec2State> Function(Int)>(symbol: 'codec2_create')
external Pointer<Codec2State> codec2Create(int mode);

/// `void codec2_destroy(struct CODEC2 *codec2_state)`
@Native<Void Function(Pointer<Codec2State>)>(symbol: 'codec2_destroy')
external void codec2Destroy(Pointer<Codec2State> state);

/// `void codec2_encode(struct CODEC2 *codec2_state, unsigned char bytes[], short speech_in[])`
///
/// One frame: samplesPerFrame 16-bit samples in, bytesPerFrame bytes out. Short enough (well under a
/// millisecond) to call on the main isolate.
@Native<Void Function(Pointer<Codec2State>, Pointer<Uint8>, Pointer<Int16>)>(
    symbol: 'codec2_encode', isLeaf: true)
external void codec2Encode(Pointer<Codec2State> state, Pointer<Uint8> bytes, Pointer<Int16> speechIn);

/// `void codec2_decode(struct CODEC2 *codec2_state, short speech_out[], const unsigned char bytes[])`
@Native<Void Function(Pointer<Codec2State>, Pointer<Int16>, Pointer<Uint8>)>(
    symbol: 'codec2_decode', isLeaf: true)
external void codec2Decode(Pointer<Codec2State> state, Pointer<Int16> speechOut, Pointer<Uint8> bytes);

/// `int codec2_samples_per_frame(struct CODEC2 *codec2_state)`
@Native<Int Function(Pointer<Codec2State>)>(symbol: 'codec2_samples_per_frame', isLeaf: true)
external int codec2SamplesPerFrame(Pointer<Codec2State> state);

/// `int codec2_bytes_per_frame(struct CODEC2 *codec2_state)`
@Native<Int Function(Pointer<Codec2State>)>(symbol: 'codec2_bytes_per_frame', isLeaf: true)
external int codec2BytesPerFrame(Pointer<Codec2State> state);
