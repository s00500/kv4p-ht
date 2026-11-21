import 'package:flutter_test/flutter_test.dart';

import 'afsk_demod_test.dart' show demodulate;
import 'wav_util.dart';

/// Real hardware captures of the full RX chain: a HackRF transmitted five
/// APRS packets, the KV4P-HT (SA818, RX de-emphasis on) received them, the
/// ESP32 sampled and Opus-encoded the audio (24 kbps) and sent it over BLE;
/// these files are the host-side Opus decode at 16 kHz
/// (tools/hwtest/aprs_rx_test.py). direwolf decodes 4/5 and 5/5 of them.
///
///  - flat: the station transmitted flat audio, so after the radio's
///    de-emphasis 2200 Hz arrives ~5 dB weaker than 1200 Hz.
///  - preemph: the station transmitted pre-emphasized audio (the common case).
void main() {
  for (final f in ['hw_rx_flat_emph_16k.wav', 'hw_rx_preemph_emph_16k.wav']) {
    test('decodes all packets in hardware capture $f', () {
      final packets = demodulate(readWav16kMono('test/aprs/fixtures/$f'));
      final ids = packets
          .map((p) => p.toString())
          .where((s) => s.contains('kv4p rx test'))
          .toSet();
      expect(ids.length, 5);
    });
  }
}
