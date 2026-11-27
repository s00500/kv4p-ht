// M17 TX through the real RadioService, ProtocolSender, FrameParser, Codec2 encoder and M17TxController.
// Only the BLE link and the microphone are fakes.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/core/constants/radio_constants.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
import 'package:kv4p_ht/m17/m17_voice_encoder.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';

import 'fakes.dart';

/// Connected, initialized radio tuned to 145.4125 MHz with the user's narrow bandwidth.
Future<(RadioService, FakeBle)> tunedRadio({int firmware = 19, bool m17Mode = true}) async {
  final ble = FakeBle(firmware: firmware);
  final radio = RadioService(ble);
  ble.receive(0x06); // HELLO
  final version = await radio.initialize();
  expect(version?.version, firmware);
  await radio.setM17Mode(m17Mode, apply: false);
  await radio.setFilters(preEmphasis: true);
  await radio.tuneToFrequency(145.4125, bandwidth: RadioConstants.narrowBandwidth);
  ble.writes.clear();
  return (radio, ble);
}

/// 16 kHz speech-like test signal as little-endian PCM16 bytes.
Uint8List testPcm(int samples) {
  final bd = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    final t = i / 16000;
    final v = 6000 * math.sin(2 * math.pi * 220 * t) + 3000 * math.sin(2 * math.pi * 1210 * t + 1) +
        1500 * math.sin(2 * math.pi * 2630 * t);
    bd.setInt16(i * 2, v.round(), Endian.little);
  }
  return bd.buffer.asUint8List();
}

void main() {
  final params = M17StartParams(source: 'OE1LBS', destination: '@ALL', can: 3);

  group('RadioService', () {
    test('M17 mode sends GROUP with 25 kHz and FILTERS off; FM restores the user choice', () async {
      final (radio, ble) = await tunedRadio(m17Mode: false);
      expect(radio.supportsM17, isTrue);

      await radio.tuneToFrequency(145.4125);
      expect(ble.sent(cmdGroup).last[7], RadioConstants.narrowBandwidth);

      await radio.setM17Mode(true);
      expect(ble.sent(cmdFilters).last.sublist(7), [0x00]);
      expect(ble.sent(cmdGroup).last[7], RadioConstants.wideBandwidth);
      expect(radio.bandwidth, RadioConstants.narrowBandwidth); // the user's setting is kept
      expect(radio.effectiveBandwidth, RadioConstants.wideBandwidth);

      // Filter changes while in M17 mode are remembered, not sent.
      await radio.setFilters(preEmphasis: true, highPass: true);
      expect(ble.sent(cmdFilters).last.sublist(7), [0x00]);
      await radio.tuneToFrequency(145.5);
      expect(ble.sent(cmdGroup).last[7], RadioConstants.wideBandwidth);

      await radio.setM17Mode(false);
      expect(ble.sent(cmdFilters).last.sublist(7), [0x03]);
      expect(ble.sent(cmdGroup).last[7], RadioConstants.narrowBandwidth);
    });

    test('startM17 needs firmware 19 and M17 mode', () async {
      final (old, _) = await tunedRadio(firmware: 18);
      expect(old.supportsM17, isFalse);
      await expectLater(old.startM17(params), throwsStateError);

      final (radio, _) = await tunedRadio(m17Mode: false);
      await expectLater(radio.startM17(params), throwsStateError);
    });

    test('START keys up, TX_DONE returns to RX and is reported', () async {
      final (radio, ble) = await tunedRadio();
      final reports = <M17TxDone>[];
      radio.m17TxDoneStream.listen(reports.add);

      await radio.startM17(params);
      expect(radio.mode, RadioMode.tx);
      expect(radio.m17TxActive, isTrue);
      expect(ble.sent(cmdM17Start).single.sublist(7), params.toBytes());
      await expectLater(radio.startM17(params), throwsStateError); // one at a time

      ble.txDone(ok: true, frames: 250, underruns: 1, dropped: 2);
      await settle();
      expect(reports.single.frames, 250);
      expect(reports.single.underruns, 1);
      expect(reports.single.dropped, 2);
      expect(radio.mode, RadioMode.rx);
      expect(radio.m17TxActive, isFalse);
    });
  });

  group('M17TxController', () {
    late RadioService radio;
    late FakeBle ble;
    late FakeMic mic;
    late M17TxController tx;
    late List<M17TxStatus> statuses;

    Future<void> setUpTx({int firmware = 19, Duration doneTimeout = M17TxController.defaultDoneTimeout}) async {
      (radio, ble) = await tunedRadio(firmware: firmware);
      mic = FakeMic();
      tx = M17TxController(radio: radio, microphone: mic, doneTimeout: doneTimeout);
      statuses = [];
      tx.statusStream.listen(statuses.add);
    }

    tearDown(() => tx.dispose());

    test('PTT: START, one VOICE per 40 ms of audio, padded last payload, END, then TX_DONE', () async {
      await setUpTx();
      await tx.pttDown(params);
      expect(tx.status.phase, M17TxPhase.transmitting);
      expect(mic.recording, isTrue);
      expect(ble.commands(), [cmdM17Start]);
      expect(ble.writes.first, frame(cmdM17Start, params.toBytes()));

      // 2 s of audio in recorder-sized chunks (512 samples), then 150 more samples.
      final pcm = testPcm(32000 + 150);
      for (var off = 0; off < pcm.length; off += 1024) {
        mic.push(Uint8List.sublistView(pcm, off, math.min(off + 1024, pcm.length)));
      }
      await settle();
      expect(ble.sent(cmdM17Voice).length, 50);

      await tx.pttUp();
      await settle();
      expect(mic.recording, isFalse);
      expect(tx.status.phase, M17TxPhase.finishing);
      expect(tx.status.payloadsSent, 51);
      expect(ble.commands(), [cmdM17Start, ...List.filled(51, cmdM17Voice), cmdM17End]);
      expect(ble.writes.last, frame(cmdM17End));

      // Same payloads as encoding the whole recording at once, one 16-byte payload per VOICE command.
      final reference = M17VoiceEncoder();
      final expected = [...reference.addPcm16kBytes(pcm), reference.flush()!];
      reference.dispose();
      final voice = ble.sent(cmdM17Voice);
      for (var i = 0; i < voice.length; i++) {
        expect(voice[i].sublist(4, 7), [cmdM17Voice, 16, 0]);
        expect(voice[i].sublist(7), expected[i], reason: 'payload $i');
      }

      // A second press while the radio is still sending its queue is ignored.
      await tx.pttDown(params);
      await tx.pttUp();
      expect(ble.sent(cmdM17Start).length, 1);

      ble.txDone(ok: true, frames: 51);
      await settle();
      expect(tx.status.phase, M17TxPhase.done);
      expect(tx.status.result!.frames, 51);
      expect(tx.status.error, isNull);
      expect(radio.mode, RadioMode.rx);
      expect(statuses.map((s) => s.phase).toSet(),
          {M17TxPhase.transmitting, M17TxPhase.finishing, M17TxPhase.done});
    });

    test('START rejected (ok = 0): microphone stops, error shown, no END', () async {
      await setUpTx();
      await tx.pttDown(params);
      ble.txDone(ok: false);
      await settle();
      expect(tx.status.phase, M17TxPhase.failed);
      expect(tx.status.error, contains('rejected'));
      expect(tx.status.result!.ok, isFalse);
      expect(mic.recording, isFalse);
      mic.push(testPcm(2000));
      await tx.pttUp();
      await settle();
      expect(ble.commands(), [cmdM17Start]);
      expect(radio.mode, RadioMode.rx);
    });

    test('aborted mid-stream reports the counters', () async {
      await setUpTx();
      await tx.pttDown(params);
      mic.push(testPcm(6400));
      ble.txDone(ok: false, frames: 40, underruns: 3);
      await settle();
      expect(tx.status.phase, M17TxPhase.failed);
      expect(tx.status.error, contains('aborted'));
      expect(tx.status.result!.underruns, 3);
    });

    test('release while the microphone is still starting ends the stream', () async {
      await setUpTx();
      mic.gate = Completer<void>();
      final down = tx.pttDown(params);
      await settle();
      expect(ble.commands(), [cmdM17Start]);
      await tx.pttUp();
      mic.gate!.complete();
      await down;
      await settle();
      expect(mic.recording, isFalse);
      expect(ble.commands(), [cmdM17Start, cmdM17End]);
      expect(tx.status.phase, M17TxPhase.finishing);
    });

    test('microphone failure ends the stream and is reported with the result', () async {
      await setUpTx();
      mic.fail = true;
      await tx.pttDown(params);
      await settle();
      expect(ble.commands(), [cmdM17Start, cmdM17End]);
      ble.txDone(ok: true, frames: 0);
      await settle();
      expect(tx.status.phase, M17TxPhase.failed);
      expect(tx.status.error, contains('Microphone'));
    });

    test('no TX_DONE: times out and frees the radio', () async {
      await setUpTx(doneTimeout: const Duration(milliseconds: 50));
      await tx.pttDown(params);
      mic.push(testPcm(1280));
      await tx.pttUp();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(tx.status.phase, M17TxPhase.failed);
      expect(tx.status.error, contains('report'));
      expect(radio.m17TxActive, isFalse);
      expect(radio.mode, RadioMode.rx);
    });

    test('disconnect during TX stops the microphone and fails', () async {
      await setUpTx();
      await tx.pttDown(params);
      ble.dropLink();
      await settle();
      expect(tx.status.phase, M17TxPhase.failed);
      expect(mic.recording, isFalse);
    });

    test('old firmware or invalid settings: nothing is sent', () async {
      await setUpTx(firmware: 18);
      await tx.pttDown(params);
      expect(tx.status.phase, M17TxPhase.failed);
      expect(tx.status.error, contains('firmware 19'));
      expect(ble.writes, isEmpty);
      expect(mic.starts, 0);

      await tx.pttDown(M17StartParams(source: 'BAD_CALL'));
      expect(tx.status.error, contains('Callsign'));
      expect(ble.writes, isEmpty);
    });
  });
}
