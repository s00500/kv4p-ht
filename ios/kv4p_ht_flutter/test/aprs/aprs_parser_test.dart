import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/aprs/aprs.dart';

String payloadOf(AprsPacket p) => String.fromCharCodes(p.payload);

void main() {
  group('message formatting (APRS 1.0.1 ch. 14)', () {
    AprsPacketBuilder builder() => AprsPacketBuilder()
        .source('OE1LBS', ssid: 7)
        .destination('APRS')
        .widePath();

    test('message with number: addressee padded to 9 chars', () {
      final p = builder().message('N0CALL', 'Hello World', msgNumber: '12').buildMessage();
      expect(payloadOf(p), ':N0CALL   :Hello World{12');
      expect(p.toTnc2(), 'OE1LBS-7>APRS,WIDE1-1,WIDE2-1::N0CALL   :Hello World{12');
    });

    test('message without number (no ack requested)', () {
      final p = builder().message('N0CALL-10', 'hi').buildMessage();
      expect(payloadOf(p), ':N0CALL-10:hi');
    });

    test('reply-ack formats', () {
      expect(payloadOf(builder()
              .message('N0CALL', 'hi', msgNumber: 'AB', replyAck: '')
              .buildMessage()),
          ':N0CALL   :hi{AB}');
      expect(payloadOf(builder()
              .message('N0CALL', 'hi', msgNumber: 'AB', replyAck: '3C')
              .buildMessage()),
          ':N0CALL   :hi{AB}3C');
    });

    test('ack and rej', () {
      expect(MessagePacket.ack(targetCallsign: 'n0call-9', messageNumber: '12').toString(),
          ':N0CALL-9 :ack12');
      expect(MessagePacket.reject(targetCallsign: 'N0CALL', messageNumber: '12').toString(),
          ':N0CALL   :rej12');
      // A reply-ack message id is echoed verbatim
      expect(MessagePacket.ack(targetCallsign: 'N0CALL', messageNumber: 'MM}AA').toString(),
          ':N0CALL   :ackMM}AA');
    });
  });

  group('message parsing', () {
    MessagePacket parse(String tnc2) => AprsParser.parse(tnc2)!.message!;

    test('plain numbered message', () {
      final m = parse('N0CALL>APRS::OE1LBS-7 :Hello there{42');
      expect(m.targetCallsign, 'OE1LBS-7');
      expect(m.messageBody, 'Hello there');
      expect(m.messageNumber, '42');
      expect(m.replyAck, isNull);
      expect(m.needsAck, isTrue);
      expect(m.rawMessageId, '42');
    });

    test('unnumbered message', () {
      final m = parse('N0CALL>APRS::OE1LBS   :no ack wanted');
      expect(m.targetCallsign, 'OE1LBS');
      expect(m.messageBody, 'no ack wanted');
      expect(m.needsAck, isFalse);
    });

    test('reply-ack message {MM}AA and {MM}', () {
      var m = parse('N0CALL>APRS::OE1LBS-7 :reply{MM}AA');
      expect(m.messageBody, 'reply');
      expect(m.messageNumber, 'MM');
      expect(m.replyAck, 'AA');
      expect(m.rawMessageId, 'MM}AA');
      m = parse('N0CALL>APRS::OE1LBS-7 :first{MM}');
      expect(m.messageNumber, 'MM');
      expect(m.replyAck, '');
      expect(m.isReplyAckCapable, isTrue);
    });

    test('acks and rejs, incl. reply-ack and trailing CR', () {
      var m = parse('N0CALL>APRS::OE1LBS-7 :ack42');
      expect(m.isAck, isTrue);
      expect(m.messageNumber, '42');
      m = parse('N0CALL>APRS::OE1LBS-7 :ackMM}AA');
      expect(m.isAck, isTrue);
      expect(m.messageNumber, 'MM');
      m = parse('N0CALL>APRS::OE1LBS-7 :rej7\r');
      expect(m.isRej, isTrue);
      expect(m.messageNumber, '7');
    });

    test('text that merely starts with "ack" is not an ack', () {
      final m = parse('N0CALL>APRS::OE1LBS-7 :acknowledged, thanks{5');
      expect(m.isAck, isFalse);
      expect(m.messageBody, 'acknowledged, thanks');
      expect(m.messageNumber, '5');
    });

    test('round trip through builder and parser', () {
      final tx = AprsPacketBuilder()
          .source('OE1LBS', ssid: 7)
          .widePath()
          .message('N0CALL-9', 'test 1 2 3', msgNumber: '0Z', replyAck: '9')
          .buildMessage();
      final rx = AprsParser.parseAx25(tx.toAx25Frame())!;
      expect(rx.source.toString(), 'OE1LBS-7');
      expect(rx.message!.messageBody, 'test 1 2 3');
      expect(rx.message!.messageNumber, '0Z');
      expect(rx.message!.replyAck, '9');
    });
  });

  group('position', () {
    test('uncompressed position without timestamp', () {
      final p = AprsParser.parse('N0CALL>APRS:!4903.50N/07201.75W-Test 001234')!;
      expect(p.position!.latitude, closeTo(49.058333, 1e-5));
      expect(p.position!.longitude, closeTo(-72.029167, 1e-5));
      expect(p.position!.symbolCode, '-');
      expect(p.comment, 'Test 001234');
    });

    test('position with timestamp (DTI @ and /)', () {
      var p = AprsParser.parse('N0CALL>APRS:@092345z4903.50N/07201.75W>088/036')!;
      expect(p.position!.latitude, closeTo(49.058333, 1e-5));
      expect(p.position!.longitude, closeTo(-72.029167, 1e-5));
      expect(p.position!.symbolCode, '>');
      expect(p.comment, '088/036');
      p = AprsParser.parse('N0CALL>APRS:/092345z4903.50N/07201.75W>')!;
      expect(p.position!.latitude, closeTo(49.058333, 1e-5));
    });

    test('compressed position', () {
      // APRS 1.0.1 ch. 9 example
      final p = AprsParser.parse('N0CALL>APRS:=/5L!!<*e7>7P[')!;
      expect(p.position!.latitude, closeTo(49.5, 1e-3));
      expect(p.position!.longitude, closeTo(-72.75, 1e-3));
      expect(p.position!.symbolCode, '>');
    });

    test('beacon payload is messaging capable and parses back', () {
      final tx = AprsPacketBuilder()
          .source('OE1LBS', ssid: 7)
          .widePath()
          .positionLatLon(48.2082, 16.3738, symbolCode: '>')
          .withComment('KV4P')
          .buildPositionBeacon();
      expect(payloadOf(tx), '=4812.49N/01622.43E>KV4P');
      final rx = AprsParser.parseAx25(tx.toAx25Frame())!;
      expect(rx.position!.latitude, closeTo(48.2082, 1e-3));
      expect(rx.position!.longitude, closeTo(16.3738, 1e-3));
    });

    test('position ambiguity levels', () {
      String lat(int level) => Position(
            latitude: 49.058333,
            longitude: -72.029167,
            positionAmbiguity: level,
          ).toUncompressed().substring(0, 8);
      expect(lat(0), '4903.50N');
      expect(lat(1), '4903.5 N');
      expect(lat(2), '4903.  N');
      expect(lat(3), '490 .  N');
      expect(lat(4), '49  .  N');
    });
  });
}
