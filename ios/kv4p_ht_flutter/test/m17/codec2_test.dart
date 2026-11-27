// Codec2 3200 through dart:ffi against the official codec2 1.2 tools.
//
// fixtures/speech_8k_s16le.raw: 8 kHz mono s16le speech (48006 samples, 300 full 20 ms frames).
// fixtures/speech_c2_3200.bin: `c2enc 3200 speech_8k_s16le.raw out.c2` with the 7-byte .c2 header removed.
// The decoder is checked against `c2dec 3200` of that bitstream by hash (96000 bytes, FNV-1a 64).
import 'dart:io';
import 'dart:typed_data';

import 'package:codec2_ffi/codec2_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixtures = 'test/m17/fixtures';
const _decodedLength = 96000;
const _decodedFnv1a64 = 0x0fe81e048416523c;

int _fnv1a64(Uint8List data) {
  var h = 0xcbf29ce484222325;
  for (final b in data) {
    h ^= b;
    h *= 0x100000001b3; // wraps modulo 2^64 on the VM
  }
  return h;
}

Int16List _readPcm(String path) {
  final bytes = File(path).readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  return Int16List.fromList(List.generate(bytes.length ~/ 2, (i) => bd.getInt16(i * 2, Endian.little)));
}

void main() {
  test('3200 mode frame geometry', () {
    final c2 = Codec2(Codec2Mode.mode3200);
    expect(c2.samplesPerFrame, 160);
    expect(c2.bytesPerFrame, 8);
    c2.dispose();
    expect(c2.isDisposed, isTrue);
    expect(() => c2.encode(Int16List(160)), throwsStateError);
  });

  test('encoder output is bit-exact with c2enc 3200', () {
    final pcm = _readPcm('$_fixtures/speech_8k_s16le.raw');
    final reference = File('$_fixtures/speech_c2_3200.bin').readAsBytesSync();
    final c2 = Codec2();
    final frames = pcm.length ~/ c2.samplesPerFrame;
    expect(frames, 300);
    expect(reference.length, frames * c2.bytesPerFrame);

    final out = Uint8List(frames * c2.bytesPerFrame);
    for (var f = 0; f < frames; f++) {
      final frame = Int16List.sublistView(pcm, f * 160, f * 160 + 160);
      c2.encodeInto(frame, out, f * c2.bytesPerFrame);
    }
    c2.dispose();

    var firstMismatch = -1;
    for (var i = 0; i < out.length; i++) {
      if (out[i] != reference[i]) {
        firstMismatch = i;
        break;
      }
    }
    expect(firstMismatch, -1,
        reason: 'first differing byte at $firstMismatch (frame ${firstMismatch ~/ 8})');
  });

  test('decoder output matches c2dec 3200', () {
    final reference = File('$_fixtures/speech_c2_3200.bin').readAsBytesSync();
    final c2 = Codec2();
    final out = BytesBuilder(copy: false);
    for (var off = 0; off < reference.length; off += 8) {
      final pcm = c2.decode(Uint8List.sublistView(reference, off, off + 8));
      expect(pcm.length, 160);
      out.add(pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes));
    }
    c2.dispose();
    final decoded = out.takeBytes();
    expect(decoded.length, _decodedLength);
    expect(_fnv1a64(decoded), _decodedFnv1a64);
  });

  test('rejects wrong frame sizes', () {
    final c2 = Codec2();
    expect(() => c2.encode(Int16List(159)), throwsArgumentError);
    expect(() => c2.decode(Uint8List(7)), throwsArgumentError);
    expect(() => c2.encodeInto(Int16List(160), Uint8List(8), 1), throwsRangeError);
    c2.dispose();
  });
}
