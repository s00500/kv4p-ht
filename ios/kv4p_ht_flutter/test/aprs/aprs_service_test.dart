import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/aprs/aprs.dart';
import 'package:kv4p_ht/audio/audio_service.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';

import 'wav_util.dart';

class FakeAudioService implements AudioService {
  final pcm = StreamController<Int16List>.broadcast();

  @override
  Stream<Int16List> get decodedPcmStream => pcm.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeRadioService implements RadioService {
  final frames = <Uint8List>[];

  @override
  Future<bool> sendAprsPacket(Uint8List ax25Frame, {Duration timeout = const Duration(seconds: 6)}) async {
    frames.add(ax25Frame);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('RX: decoded PCM reaches packetStream as parsed APRS packets', () async {
    final audio = FakeAudioService();
    final service = AprsService(audioService: audio, radioService: FakeRadioService())
      ..setCallsign('OE1LBS', ssid: 7)
      ..startReceiving();
    final received = <AprsPacket>[];
    service.packetStream.listen(received.add);

    final pcm = readWav16kMono('test/aprs/fixtures/radio_capture_2pk_16k.wav');
    for (var i = 0; i < pcm.length; i += 320) {
      audio.pcm.add(Int16List.sublistView(pcm, i, i + 320 > pcm.length ? pcm.length : i + 320));
    }
    await Future<void>.delayed(Duration.zero);

    expect(received, hasLength(2));
    expect(received.first.toTnc2(), 'OE1LBS-7>APRS,WIDE1-1,WIDE2-1::CQ       :test');
    expect(service.packetsDecoded, 2);
    expect(service.packetErrors, 0);
    expect(service.recentPackets, hasLength(2));
    service.dispose();
  });

  test('TX: message frame with CRC, configured path, queued sends', () async {
    final radio = FakeRadioService();
    final service = AprsService(audioService: FakeAudioService(), radioService: radio)
      ..setCallsign('oe1lbs', ssid: 7)
      ..setDigipeaters(['WIDE2-2']);

    // Two sends at once are queued rather than throwing "Already transmitting"
    await Future.wait([
      service.sendMessage('N0CALL-9', 'hello', messageNumber: '01'),
      service.sendAck('N0CALL-9', '5X}01'),
    ]);

    expect(radio.frames, hasLength(2));
    final msg = Ax25Decoder.decode(radio.frames[0])!;
    expect(msg.toString(), 'OE1LBS-7>APRS via WIDE2-2::N0CALL-9 :hello{01');
    final ack = Ax25Decoder.decode(radio.frames[1])!;
    expect(String.fromCharCodes(ack.payload), ':N0CALL-9 :ack5X}01');
    service.dispose();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('TX duration estimate covers the firmware TX sequence', () {
    // 170 ms fixed + (156 flags * 8 + 60 bytes * 8 * 1.05) bits / 1200 baud
    final d = AprsService.estimateTxDuration(60);
    expect(d.inMilliseconds, greaterThan(1000 + 800));
    expect(d.inMilliseconds, lessThan(3000));
  });
}
