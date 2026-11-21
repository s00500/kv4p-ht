import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/aprs/aprs.dart';

/// Message service with a fake clock and a captured transmit queue
class Harness {
  DateTime now = DateTime(2026, 1, 1, 12);
  final sent = <String>[];
  late final AprsMessageService service;

  Harness({String myCall = 'OE1LBS-7'}) {
    service = AprsMessageService(
      transmit: (p) async => sent.add(p.toString()),
      myCallsign: () => myCall,
      clock: () => now,
    );
  }

  void receive(String tnc2) => service.handlePacket(AprsParser.parse(tnc2)!);

  void advance(Duration d) {
    now = now.add(d);
    service.processRetries();
  }
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('outgoing messages', () {
    test('numbered with a 2 char id, retried, then failed', () async {
      final h = Harness();
      final msg = await h.service.send('n0call-9', 'hello');
      expect(msg.messageNumber, '01');
      expect(h.sent, [':N0CALL-9 :hello{01']);
      expect(msg.status, AprsMessageStatus.pending);

      h.advance(const Duration(seconds: 29));
      await settle();
      expect(h.sent, hasLength(1));
      h.advance(const Duration(seconds: 1));
      await settle();
      expect(h.sent, hasLength(2));
      expect(h.sent.last, ':N0CALL-9 :hello{01');

      for (final wait in [60, 120, 240]) {
        h.advance(Duration(seconds: wait));
        await settle();
      }
      expect(h.sent, hasLength(5));
      expect(msg.status, AprsMessageStatus.pending);
      h.advance(const Duration(seconds: 240));
      await settle();
      expect(h.sent, hasLength(5));
      expect(msg.status, AprsMessageStatus.failed);
    });

    test('ack stops retries; ack from another station is ignored', () async {
      final h = Harness();
      final msg = await h.service.send('N0CALL-9', 'hello');
      h.receive('N0CALL-5>APRS::OE1LBS-7 :ack01');
      expect(msg.status, AprsMessageStatus.pending);
      h.receive('N0CALL-9>APRS,WIDE1-1*::OE1LBS-7 :ack01');
      expect(msg.status, AprsMessageStatus.acked);
      h.advance(const Duration(minutes: 10));
      await settle();
      expect(h.sent, hasLength(1));
      // We never ack an ack
      expect(h.sent.where((s) => s.contains(':ack')), isEmpty);
    });

    test('rej marks message rejected', () async {
      final h = Harness();
      final msg = await h.service.send('N0CALL', 'hello');
      h.receive('N0CALL>APRS::OE1LBS-7 :rej01');
      expect(msg.status, AprsMessageStatus.rejected);
    });

    test('bulletins and CQ are sent once without message number', () async {
      final h = Harness();
      final msg = await h.service.send('BLN1', 'net tonight');
      expect(h.sent, [':BLN1     :net tonight']);
      expect(msg.status, AprsMessageStatus.sent);
      await h.service.send('CQ', 'anyone?');
      expect(h.sent.last, ':CQ       :anyone?');
      h.advance(const Duration(minutes: 5));
      await settle();
      expect(h.sent, hasLength(2));
    });

    test('message numbers continue from the persisted sequence', () async {
      final saved = <int>[];
      final service = AprsMessageService(
        transmit: (_) async {},
        myCallsign: () => 'OE1LBS',
        initialSequence: 35,
        onSequenceChanged: saved.add,
      );
      expect((await service.send('N0CALL', 'a')).messageNumber, '10');
      expect((await service.send('N0CALL', 'b')).messageNumber, '11');
      expect(saved, [36, 37]);
    });

    test('rejects invalid text', () {
      final h = Harness();
      expect(() => h.service.send('N0CALL', 'a{b'), throwsArgumentError);
      expect(() => h.service.send('N0CALL', 'x' * 68), throwsArgumentError);
      expect(() => h.service.send('TOOLONGCALL', 'x'), throwsArgumentError);
    });
  });

  group('incoming messages', () {
    test('addressed to my full call: shown and acked', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS,WIDE1-1::OE1LBS-7 :hi there{42');
      expect(h.service.messages, hasLength(1));
      final m = h.service.messages.single;
      expect(m.peer, 'N0CALL-9');
      expect(m.text, 'hi there');
      expect(m.isOutgoing, isFalse);
      expect(h.sent, [':N0CALL-9 :ack42']);
    });

    test('addressed to my base call (no SSID): shown, not acked', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS   :for any of my stations{7');
      expect(h.service.messages, hasLength(1));
      expect(h.service.messages.single.addressee, 'OE1LBS');
      expect(h.sent, isEmpty);
    });

    test('addressee matching is case-insensitive', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::oe1lbs-7 :lower{1');
      expect(h.service.messages, hasLength(1));
      expect(h.sent, [':N0CALL-9 :ack1']);
    });

    test('other stations\' messages and my own digipeated copies are ignored',
        () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS-9 :not me{1');
      h.receive('N0CALL-9>APRS::OE1XYZ   :not me{2');
      h.receive('OE1LBS-7>APRS,DIGI*::OE1LBS-7 :to myself{3');
      expect(h.service.messages, isEmpty);
      expect(h.sent, isEmpty);
    });

    test('unnumbered message is shown but not acked', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS-7 :no number');
      expect(h.service.messages, hasLength(1));
      expect(h.sent, isEmpty);
    });

    test('duplicates shown once; acked again only after the holdoff', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS-7 :dup test{42');
      // Digipeated copy two seconds later
      h.advance(const Duration(seconds: 2));
      h.receive('N0CALL-9>APRS,WIDE1-1*::OE1LBS-7 :dup test{42');
      expect(h.service.messages, hasLength(1));
      expect(h.sent, hasLength(1));
      // Sender retries because it did not hear our ack
      h.advance(const Duration(seconds: 30));
      h.receive('N0CALL-9>APRS::OE1LBS-7 :dup test{42');
      expect(h.service.messages, hasLength(1));
      expect(h.sent, [':N0CALL-9 :ack42', ':N0CALL-9 :ack42']);
      // Same number after the duplicate window is a new message
      h.advance(const Duration(minutes: 31));
      h.receive('N0CALL-9>APRS::OE1LBS-7 :dup test{42');
      expect(h.service.messages, hasLength(2));
    });

    test('same text from another station is not a duplicate', () {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS-7 :hello{1');
      h.receive('N0CALL-8>APRS::OE1LBS-7 :hello{1');
      expect(h.service.messages, hasLength(2));
    });
  });

  group('reply-ack', () {
    test('incoming {MM}AA acks our message AA and is acked with ackMM}AA',
        () async {
      final h = Harness();
      final out = await h.service.send('N0CALL-9', 'question?');
      expect(out.messageNumber, '01');
      h.receive('N0CALL-9>APRS::OE1LBS-7 :answer{5X}01');
      expect(out.status, AprsMessageStatus.acked);
      expect(h.service.messages.last.text, 'answer');
      expect(h.sent.last, ':N0CALL-9 :ack5X}01');
    });

    test('we answer reply-ack capable stations in {MM}AA format', () async {
      final h = Harness();
      h.receive('N0CALL-9>APRS::OE1LBS-7 :ping{5X}');
      expect(h.sent.last, ':N0CALL-9 :ack5X}');
      await h.service.send('N0CALL-9', 'pong');
      expect(h.sent.last, ':N0CALL-9 :pong{01}5X');
      // Stations that never used reply-ack get the plain format
      await h.service.send('N0CALL-8', 'plain');
      expect(h.sent.last, ':N0CALL-8 :plain{02');
    });

    test('old style ackMM}AA acks MM', () async {
      final h = Harness();
      final out = await h.service.send('N0CALL-9', 'hello');
      h.receive('N0CALL-9>APRS::OE1LBS-7 :ack01}7Q');
      expect(out.status, AprsMessageStatus.acked);
    });
  });
}
