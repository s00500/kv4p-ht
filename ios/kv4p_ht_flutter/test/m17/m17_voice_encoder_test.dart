import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:codec2_ffi/codec2_ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/m17/decimator.dart';
import 'package:kv4p_ht/m17/m17_voice_encoder.dart';

double db(double gain) => 20 * math.log(gain) / math.ln10;

Int16List sine16k(double hz, int n, {double amplitude = 10000}) =>
    Int16List.fromList(List.generate(n, (i) => (amplitude * math.sin(2 * math.pi * hz * i / 16000)).round()));

double rms(List<double> x) => math.sqrt(x.fold<double>(0, (a, v) => a + v * v) / x.length);

Uint8List bytesOf(Int16List s) => Uint8List.fromList(s.buffer.asUint8List(s.offsetInBytes, s.lengthInBytes));

Int16List readPcm(String path) {
  final bytes = File(path).readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  return Int16List.fromList(List.generate(bytes.length ~/ 2, (i) => bd.getInt16(i * 2, Endian.little)));
}

void main() {
  group('16 -> 8 kHz decimator', () {
    test('filter response: flat voice band, alias band suppressed', () {
      expect(Decimator16kTo8k.gainAt(0), closeTo(1, 1e-9));
      for (final hz in [300.0, 1000.0, 2000.0, 3000.0, 3400.0]) {
        expect(db(Decimator16kTo8k.gainAt(hz)).abs(), lessThan(0.1), reason: '$hz Hz');
      }
      for (var hz = 4400.0; hz <= 8000; hz += 50) {
        expect(db(Decimator16kTo8k.gainAt(hz)), lessThan(-58), reason: '$hz Hz');
      }
    });

    test('a 5 kHz tone does not alias to 3 kHz, 1 kHz passes', () {
      double outRms(double hz) {
        final y = Decimator16kTo8k().process(sine16k(hz, 16000));
        return rms(y.sublist(100)); // skip the filter start-up
      }

      final ref = 10000 / math.sqrt2;
      expect(db(outRms(1000) / ref).abs(), lessThan(0.1));
      expect(db(outRms(5000) / ref), lessThan(-58));
    });

    test('output does not depend on how the input is split', () {
      final x = sine16k(1234, 4001);
      final whole = Decimator16kTo8k().process(x);
      final d = Decimator16kTo8k();
      final parts = <double>[];
      var off = 0;
      for (final n in [1, 2, 3, 160, 7, 999, 1, 2828]) {
        parts.addAll(d.process(Int16List.sublistView(x, off, off + n)));
        off += n;
      }
      expect(off, x.length);
      expect(whole.length, 2001);
      expect(parts, whole);
    });
  });

  group('M17 voice payloads', () {
    test('one payload = two consecutive Codec2 3200 frames of 160 samples', () {
      final speech = readPcm('test/m17/fixtures/speech_8k_s16le.raw');
      final enc = M17VoiceEncoder(gain: 1.0);
      final payloads = enc.addPcm8k(Int16List.sublistView(speech, 0, 320 * 10));
      expect(payloads.length, 10);

      final reference = File('test/m17/fixtures/speech_c2_3200.bin').readAsBytesSync();
      for (var i = 0; i < payloads.length; i++) {
        expect(payloads[i].length, 16);
        expect(payloads[i], reference.sublist(i * 16, i * 16 + 16), reason: 'payload $i');
      }
      expect(enc.payloadsEncoded, 10);
      enc.dispose();
    });

    test('a payload is emitted every 320 samples at 8 kHz (640 at 16 kHz)', () {
      final enc = M17VoiceEncoder();
      // Output sample m is taken at input 2m: 638 inputs give 319 outputs, the 320th comes with input 638.
      expect(enc.addPcm16k(sine16k(500, 638)), isEmpty);
      expect(enc.pendingSamples, 319);
      expect(enc.addPcm16k(sine16k(500, 2)).length, 1);
      expect(enc.pendingSamples, 0);
      expect(enc.addPcm16k(sine16k(500, 640 * 3 + 100)).length, 3);
      expect(enc.pendingSamples, 50);
      enc.dispose();
    });

    test('recorder byte chunks of any size (odd included) give the same payloads', () {
      final pcm = bytesOf(sine16k(700, 16000) /* 1 s */);
      final oneShot = M17VoiceEncoder();
      final expected = oneShot.addPcm16kBytes(pcm);
      oneShot.dispose();
      expect(expected.length, 25);

      final enc = M17VoiceEncoder();
      final got = <Uint8List>[];
      final rng = math.Random(4);
      var off = 0;
      while (off < pcm.length) {
        final n = math.min(1 + rng.nextInt(1500), pcm.length - off);
        got.addAll(enc.addPcm16kBytes(Uint8List.sublistView(pcm, off, off + n)));
        off += n;
      }
      enc.dispose();
      expect(got, expected);
    });

    test('flush pads the last partial 40 ms with silence', () {
      final speech = readPcm('test/m17/fixtures/speech_8k_s16le.raw');
      final enc = M17VoiceEncoder(gain: 1.0);
      expect(enc.addPcm8k(Int16List.sublistView(speech, 0, 100)), isEmpty);
      final last = enc.flush();
      expect(last, isNotNull);
      expect(enc.flush(), isNull);
      enc.dispose();

      final padded = Int16List(320)..setRange(0, 100, speech);
      final c2 = Codec2();
      final expected = [
        ...c2.encode(Int16List.sublistView(padded, 0, 160)),
        ...c2.encode(Int16List.sublistView(padded, 160, 320)),
      ];
      c2.dispose();
      expect(last, expected);
    });

    test('flush with nothing pending sends nothing', () {
      final enc = M17VoiceEncoder();
      enc.addPcm16k(sine16k(500, 640));
      expect(enc.flush(), isNull);
      enc.dispose();
    });

    test('gain is applied and the result saturates instead of wrapping', () {
      final loud = Int16List.fromList(List.filled(320, 30000));
      final clipped = Int16List.fromList(List.filled(320, 32767));
      final encA = M17VoiceEncoder(gain: 2.0);
      final encB = M17VoiceEncoder(gain: 1.0);
      expect(encA.addPcm8k(loud).single, encB.addPcm8k(clipped).single);
      encA.dispose();
      encB.dispose();
    });
  });
}
