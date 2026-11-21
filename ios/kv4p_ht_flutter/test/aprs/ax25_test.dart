import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/aprs/aprs.dart';

void main() {
  group('CRC-CCITT (AX.25 FCS)', () {
    test('matches the CRC-16/X-25 check value', () {
      final data = Uint8List.fromList('123456789'.codeUnits);
      // CRC-16/X-25 check value is 0x906E, sent LSB first
      expect(CrcCcitt.getFcsBytes(data), [0x6E, 0x90]);
      expect(CrcCcitt.validate(CrcCcitt.appendFcs(data)), isTrue);
    });

    test('detects a corrupted frame', () {
      final frame = CrcCcitt.appendFcs(Uint8List.fromList('hello'.codeUnits));
      frame[2] ^= 0x01;
      expect(CrcCcitt.validate(frame), isFalse);
    });
  });

  group('AX.25 address encoding', () {
    final packet = Ax25Packet(
      destination: 'APRS',
      source: 'N0CALL-7',
      path: ['WIDE1-1', 'WIDE2-1'],
      payload: Uint8List.fromList('>test'.codeUnits),
    );

    test('encodes callsigns shifted left, space padded, SSID and last bit', () {
      final raw = packet.rawBytes;
      // Destination APRS, SSID 0, not last
      expect(raw.sublist(0, 7), [0x82, 0xA0, 0xA4, 0xA6, 0x40, 0x40, 0x60]);
      // Source N0CALL-7, not last (path follows)
      expect(raw.sublist(7, 14), [0x9C, 0x60, 0x86, 0x82, 0x98, 0x98, 0x6E]);
      // WIDE1-1, not last
      expect(raw.sublist(14, 21), [0xAE, 0x92, 0x88, 0x8A, 0x62, 0x40, 0x62]);
      // WIDE2-1, last address: extension bit set
      expect(raw.sublist(21, 28), [0xAE, 0x92, 0x88, 0x8A, 0x64, 0x40, 0x63]);
      // Control UI, PID no layer 3
      expect(raw.sublist(28, 30), [0x03, 0xF0]);
      expect(String.fromCharCodes(raw.sublist(30, raw.length - 2)), '>test');
      expect(CrcCcitt.validate(raw), isTrue);
    });

    test('source is last address when there is no path', () {
      final raw = Ax25Packet(
        destination: 'APRS',
        source: 'N0CALL-15',
        payload: Uint8List.fromList('>x'.codeUnits),
      ).rawBytes;
      expect(raw[6] & 0x01, 0);
      expect(raw[13], 0x60 | (15 << 1) | 0x01);
    });

    test('a used digipeater (*) gets the H-bit', () {
      final raw = Ax25Packet(
        destination: 'APRS',
        source: 'N0CALL',
        path: ['DIGI1*', 'WIDE2-1'],
        payload: Uint8List.fromList('>x'.codeUnits),
      ).rawBytes;
      expect(raw[20], 0x80 | 0x60);
      expect(raw[27], 0x60 | (1 << 1) | 0x01);
      final parsed = AprsParser.parseAx25(
          Uint8List.sublistView(raw, 0, raw.length - 2))!;
      expect(parsed.digipeaters.first.isUsed, isTrue);
      expect(parsed.digiString, 'DIGI1*,WIDE2-1');
    });
  });

  group('AX.25 round trip', () {
    test('encode then decode with CRC', () {
      final packet = Ax25Packet(
        destination: 'APRS',
        source: 'OE1LBS-7',
        path: ['WIDE1-1', 'WIDE2-1'],
        payload: Uint8List.fromList(':N0CALL-9 :hello{01'.codeUnits),
      );
      final decoded = Ax25Decoder.decode(packet.rawBytes)!;
      expect(decoded.destination, 'APRS');
      expect(decoded.source, 'OE1LBS-7');
      expect(decoded.path, ['WIDE1-1', 'WIDE2-1']);
      expect(decoded.isUIFrame, isTrue);
      expect(String.fromCharCodes(decoded.payload), ':N0CALL-9 :hello{01');
      expect(decoded.toString(),
          'OE1LBS-7>APRS via WIDE1-1,WIDE2-1::N0CALL-9 :hello{01');
    });

    test('rejects a frame with a bad CRC', () {
      final raw = Uint8List.fromList(Ax25Packet(
        destination: 'APRS',
        source: 'OE1LBS-7',
        payload: Uint8List.fromList('>x'.codeUnits),
      ).rawBytes);
      raw[raw.length - 1] ^= 0xFF;
      expect(Ax25Decoder.decode(raw), isNull);
    });

    test('APRS parser reads the frame without FCS as delivered by the demod',
        () {
      final builder = AprsPacketBuilder()
          .source('OE1LBS', ssid: 7)
          .destination('APRS')
          .widePath()
          .message('N0CALL-9', 'hi there', msgNumber: '0A');
      final tx = builder.buildMessage();
      final frame = tx.toAx25Frame();
      // Same bytes as the transmit path (Ax25Packet) minus the FCS
      final raw = Ax25Packet(
        destination: tx.destination.toString(),
        source: tx.source.toString(),
        path: tx.digipeaters.map((d) => d.toString()).toList(),
        payload: tx.payload,
      ).rawBytes;
      expect(frame, raw.sublist(0, raw.length - 2));

      final rx = AprsParser.parseAx25(frame)!;
      expect(rx.toTnc2(), 'OE1LBS-7>APRS,WIDE1-1,WIDE2-1::N0CALL-9 :hi there{0A');
      expect(rx.type, AprsType.message);
      expect(rx.message!.targetCallsign, 'N0CALL-9');
      expect(rx.message!.messageNumber, '0A');
    });
  });
}
