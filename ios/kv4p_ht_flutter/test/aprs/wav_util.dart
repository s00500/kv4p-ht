import 'dart:io';
import 'dart:typed_data';

/// Minimal reader for 16 kHz mono 16-bit PCM WAV test fixtures.
Int16List readWav16kMono(String path) {
  final bytes = File(path).readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  var offset = 12;
  int channels = 0, rate = 0, bits = 0;
  while (offset + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = data.getUint32(offset + 4, Endian.little);
    if (id == 'fmt ') {
      channels = data.getUint16(offset + 10, Endian.little);
      rate = data.getUint32(offset + 12, Endian.little);
      bits = data.getUint16(offset + 22, Endian.little);
    } else if (id == 'data') {
      if (channels != 1 || rate != 16000 || bits != 16) {
        throw FormatException('$path: need 16 kHz mono 16 bit, got '
            '$rate Hz, $channels ch, $bits bit');
      }
      final samples = Int16List(size ~/ 2);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = data.getInt16(offset + 8 + i * 2, Endian.little);
      }
      return samples;
    }
    offset += 8 + size + (size & 1);
  }
  throw FormatException('$path: no data chunk');
}
