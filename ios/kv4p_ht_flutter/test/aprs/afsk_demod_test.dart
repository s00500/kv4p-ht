import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/aprs/aprs.dart';

import 'wav_util.dart';

/// Run the app's RX chain (DualAfskDemodulator -> AprsParser) over 16 kHz
/// PCM, fed in 20 ms chunks like AudioService.decodedPcmStream delivers it.
List<AprsPacket> demodulate(Int16List pcm, {int chunk = 320}) {
  final packets = <AprsPacket>[];
  final demod = DualAfskDemodulator(
    onPacket: (frame) => packets.add(AprsParser.parseAx25(frame)!),
  );
  for (var i = 0; i < pcm.length; i += chunk) {
    demod.addSamplesInt16(
        Int16List.sublistView(pcm, i, min(i + chunk, pcm.length)));
  }
  return packets;
}

/// Synthesize AFSK at 16 kHz for a frame (AfskModulator runs at 48 kHz;
/// its output is a pure two-tone signal, so plain 3:1 decimation is exact).
Int16List synthesize(Uint8List frameWithCrc, {double noise = 0, int seed = 1}) {
  final mod = AfskModulator()..txDelay = 20;
  mod.prepareToTransmit(frameWithCrc);
  final samples48k = mod.generateAllSamples();
  final rng = Random(seed);
  const pad = 1600; // 100 ms silence/noise around the burst
  final out = Int16List(samples48k.length ~/ 3 + 2 * pad);
  for (var i = 0; i < out.length; i++) {
    final j = (i - pad) * 3;
    var v = (j >= 0 && j < samples48k.length) ? samples48k[j] : 0.0;
    if (noise > 0) {
      // Approximately Gaussian noise
      v += noise * (rng.nextDouble() + rng.nextDouble() + rng.nextDouble() - 1.5);
    }
    out[i] = (v * 20000).round().clamp(-32768, 32767);
  }
  return out;
}

Ax25Packet frameFor(String payload, {String source = 'OE1LBS-7'}) => Ax25Packet(
      destination: 'APRS',
      source: source,
      path: ['WIDE1-1', 'WIDE2-1'],
      payload: Uint8List.fromList(payload.codeUnits),
    );

const fixtures = 'test/aprs/fixtures';

/// Packets decoded by direwolf's `atest` (1.7) on the same fixture files.
///
/// Provenance: *_16k.wav are files from the former tools/aprs_debug folder resampled to
/// 16 kHz mono with sox (+0.3 s padding); radio_capture_* are excerpts of
/// capture_143708.wav / capture_123619.wav (real SA818 over-air captures).
/// *_opus24k.wav / *_opus8k.wav went through libopus with the ESP32's
/// encoder settings (VOIP, complexity 3, VBR, SIGNAL_VOICE, 20 ms frames) at
/// 24 / 8 kbps; *_ffopus8k.wav through `ffmpeg -c:a libopus -b:a 8k
/// -application voip -ar 16000 -ac 1`.
const atestCounts = {
  'good_afsk_16k.wav': 1,
  'n0call_position_16k.wav': 1,
  'oe1lbs_testwav_16k.wav': 1,
  'real_aprs_original_16k.wav': 1,
  'test_aprs_16k.wav': 1,
  'radio_capture_2pk_16k.wav': 2,
  'radio_capture_2pk_b_16k.wav': 1,
  'good_afsk_opus24k.wav': 1,
  'n0call_position_opus24k.wav': 1,
  'oe1lbs_testwav_opus24k.wav': 1,
  'real_aprs_original_opus24k.wav': 1,
  'test_aprs_opus24k.wav': 1,
  'good_afsk_opus8k.wav': 0,
  'good_afsk_ffopus8k.wav': 0,
  'n0call_position_ffopus8k.wav': 0,
};

void main() {
  group('synthetic AFSK round trip', () {
    test('frames with bit stuffing and all byte values decode exactly', () {
      final payloads = [
        ':N0CALL-9 :hello{01',
        '=4812.49N/01622.43E>KV4P test',
        // 0x7E / 0xFF style runs force bit stuffing
        '~~~~}}}}||||\x7F\x7F',
        String.fromCharCodes(List.generate(200, (i) => 0x20 + i % 95)),
      ];
      for (final payload in payloads) {
        final frame = frameFor(payload);
        final packets = demodulate(synthesize(frame.rawBytes));
        expect(packets, hasLength(1), reason: payload);
        expect(String.fromCharCodes(packets.single.payload), payload);
        expect(packets.single.source.toString(), 'OE1LBS-7');
      }
    });

    test('chunk size does not matter', () {
      final pcm = synthesize(frameFor('>chunk test').rawBytes);
      for (final chunk in [1, 37, 320, 4096]) {
        expect(demodulate(pcm, chunk: chunk), hasLength(1), reason: '$chunk');
      }
    });

    test('identical frames retransmitted back to back are all delivered', () {
      final burst = synthesize(frameFor(':N0CALL   :retry{01').rawBytes);
      final pcm = Int16List(burst.length * 3)
        ..setAll(0, burst)
        ..setAll(burst.length, burst)
        ..setAll(burst.length * 2, burst);
      expect(demodulate(pcm), hasLength(3));
    });

    test('decodes with moderate noise', () {
      var ok = 0;
      for (var i = 0; i < 20; i++) {
        final pcm = synthesize(frameFor('>noise test $i').rawBytes,
            noise: 0.7, seed: i);
        ok += demodulate(pcm).length;
      }
      expect(ok, greaterThanOrEqualTo(18));
    });
  });

  group('WAV fixtures vs direwolf atest', () {
    for (final entry in atestCounts.entries) {
      test('${entry.key}: atest decodes ${entry.value}', () {
        final packets = demodulate(readWav16kMono('$fixtures/${entry.key}'));
        // ignore: avoid_print
        print('${entry.key}: demod=${packets.length} atest=${entry.value} '
            '${packets.map((p) => p.toTnc2()).join(' | ')}');
        expect(packets.length, greaterThanOrEqualTo(entry.value));
        for (final p in packets) {
          expect(p.hasFault, isFalse);
          expect(p.source.callsign, isNotEmpty);
        }
      });
    }

    test('decoded content of known fixtures', () {
      expect(
          demodulate(readWav16kMono('$fixtures/n0call_position_16k.wav'))
              .single
              .toTnc2(),
          'OE1LBS-7>N0CALL,WIDE1-1:!4003.50N/07501.75W-Hello from Ionosphere test');
      final radio = demodulate(readWav16kMono('$fixtures/radio_capture_2pk_16k.wav'));
      expect(radio.map((p) => p.toTnc2()).toSet(),
          {'OE1LBS-7>APRS,WIDE1-1,WIDE2-1::CQ       :test'});
      expect(radio.first.message!.targetCallsign, 'CQ');
    });
  });
}
