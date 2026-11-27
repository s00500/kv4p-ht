// M17 microphone AGC: speech at very different levels must reach Codec2 (and come out of it) at the
// same level, without clipping, and noise alone must not be boosted.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:codec2_ffi/codec2_ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/m17/m17_agc.dart';
import 'package:kv4p_ht/m17/m17_voice_encoder.dart';

Int16List readPcm(String path) {
  final bytes = File(path).readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  return Int16List.fromList(List.generate(bytes.length ~/ 2, (i) => bd.getInt16(i * 2, Endian.little)));
}

Int16List scaled(Int16List x, double g) =>
    Int16List.fromList([for (final v in x) (v * g).round().clamp(-32768, 32767).toInt()]);

/// Level of each 20 ms frame in dBFS.
List<double> frameLevels(Int16List x) => [
      for (var k = 0; k + 160 <= x.length; k += 160)
        10 *
            math.log(Iterable<int>.generate(160, (i) => x[k + i] * x[k + i]).fold<int>(0, (a, b) => a + b) /
                    160 /
                    (32768.0 * 32768.0) +
                1e-24) /
            math.ln10
    ];

double percentile(List<double> v, double p) {
  final s = [...v]..sort();
  return s[((s.length - 1) * p / 100).round()];
}

/// Speech through the default (AGC) encoder and back through Codec2: what a receiver plays.
Int16List overTheAir(Int16List speech8k) {
  final enc = M17VoiceEncoder();
  final payloads = [...enc.addPcm8k(speech8k), if (enc.flush() case final last?) last];
  enc.dispose();
  final dec = Codec2();
  final out = <int>[];
  for (final p in payloads) {
    out.addAll(dec.decode(Uint8List.sublistView(p, 0, 8)));
    out.addAll(dec.decode(Uint8List.sublistView(p, 8, 16)));
  }
  dec.dispose();
  return Int16List.fromList(out);
}

void main() {
  final speech = readPcm('test/m17/fixtures/speech_8k_s16le.raw'); // peaks about -2 dBFS

  group('M17 AGC', () {
    test('quiet, normal and clipping-loud speech all come out of Codec2 at about the same level', () {
      final p95 = <String, double>{};
      for (final (name, g) in [('quiet (-30 dB, like the first iPhone test)', 0.0316), ('normal', 1.0), ('loud (+12 dB, clipped)', 4.0)]) {
        final out = overTheAir(scaled(speech, g));
        p95[name] = percentile(frameLevels(out), 95);
        expect(p95[name], inInclusiveRange(-18.0, -10.0), reason: '$name: p95 ${p95[name]!.toStringAsFixed(1)} dBFS');
      }
      final spread = p95.values.reduce(math.max) - p95.values.reduce(math.min);
      expect(spread, lessThan(4.0), reason: '$p95');
    });

    test('without the AGC the quiet speech stays ~30 dB down (the problem it fixes)', () {
      final enc = M17VoiceEncoder(gain: 1.0);
      final quiet = scaled(speech, 0.0316);
      final payloads = [...enc.addPcm8k(quiet), if (enc.flush() case final last?) last];
      enc.dispose();
      final dec = Codec2();
      final out = <int>[
        for (final p in payloads) ...[
          ...dec.decode(Uint8List.sublistView(p, 0, 8)),
          ...dec.decode(Uint8List.sublistView(p, 8, 16)),
        ],
      ];
      dec.dispose();
      expect(percentile(frameLevels(Int16List.fromList(out)), 95), lessThan(-35.0));
    });

    test('noise alone (below the speech gate) is not boosted', () {
      final agc = M17Agc();
      final rng = math.Random(1);
      final frame = Float64List(M17Agc.frameSamples);
      final out = Int16List(M17Agc.frameSamples);
      for (var k = 0; k < 250; k++) {
        for (var i = 0; i < frame.length; i++) {
          frame[i] = (rng.nextDouble() - 0.5) * 40; // about -70 dBFS
        }
        agc.process(frame, out, 0);
      }
      expect(agc.gainDb, 0);
    });

    test('the gain stays within its limits', () {
      final agc = M17Agc();
      final out = Int16List(speech.length);
      final quiet = scaled(speech, 0.003); // -50 dB
      for (var k = 0; k + 160 <= quiet.length; k += 160) {
        agc.process(Float64List.fromList([for (var i = 0; i < 160; i++) quiet[k + i].toDouble()]), out, k);
        expect(agc.gainDb, inInclusiveRange(M17Agc.minGainDb, M17Agc.maxGainDb));
      }
    });

    test('the limiter keeps any input inside PCM16 without wrapping', () {
      final agc = M17Agc();
      final out = Int16List(M17Agc.frameSamples);
      final frame = Float64List.fromList(List.generate(M17Agc.frameSamples, (i) => (i.isEven ? 1 : -1) * 5e6));
      agc.process(frame, out, 0);
      for (var i = 0; i < out.length; i++) {
        expect(out[i].sign, i.isEven ? 1 : -1);
        expect(out[i].abs(), lessThanOrEqualTo(32767));
      }
    });
  });
}
