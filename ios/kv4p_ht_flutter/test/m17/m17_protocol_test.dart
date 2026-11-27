import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/core/constants/protocol_constants.dart';
import 'package:kv4p_ht/m17/m17_callsign.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/protocol/frame_parser.dart';
import 'package:kv4p_ht/protocol/protocol_sender.dart';

List<int> ascii(String s) => s.codeUnits;

void main() {
  group('callsign validation', () {
    test('accepts the base-40 alphabet, 1 to 9 characters', () {
      for (final call in ['OE1LBS', 'N0CALL', 'W1AW/P', 'AB-1.2', 'A', 'ABCDEFGHI', 'OE1LBS M', '0']) {
        expect(M17Callsign.validateSource(call), isNull, reason: call);
      }
    });

    test('normalizes case and surrounding spaces', () {
      expect(M17Callsign.normalize('  oe1lbs '), 'OE1LBS');
      expect(M17Callsign.validateSource('oe1lbs'), isNull);
      expect(M17Callsign.validateDestination('@all'), isNull);
    });

    test('rejects empty, too long and characters outside the alphabet', () {
      expect(M17Callsign.validateSource(''), isNotNull);
      expect(M17Callsign.validateSource('   '), isNotNull);
      expect(M17Callsign.validateSource('ABCDEFGHIJ'), isNotNull); // 10
      for (final bad in ['OE1_LBS', 'OE1LBS!', 'ÄB1', 'AB#1', '@ALL', '#ALL', 'A,B', 'AB*']) {
        expect(M17Callsign.validateSource(bad), isNotNull, reason: bad);
      }
    });

    test('destinations: @ALL, callsigns and # addresses', () {
      expect(M17Callsign.defaultDestination, '@ALL');
      for (final dst in ['@ALL', 'OE1LBS', 'M17-XOR', '#ABC', '#12345678']) {
        expect(M17Callsign.validateDestination(dst), isNull, reason: dst);
      }
      for (final bad in ['', '@ALLX', '@FOO', '#', '#123456789', 'ABCDEFGHIJ', 'A_B']) {
        expect(M17Callsign.validateDestination(bad), isNotNull, reason: bad);
      }
    });
  });

  group('M17_START', () {
    test('struct M17Start: src[10], dst[10] NUL padded, uint8 can', () {
      final bytes = M17StartParams(source: 'oe1lbs', destination: '@ALL', can: 7).toBytes();
      expect(bytes.length, 21);
      expect(bytes, [
        ...ascii('OE1LBS'), 0, 0, 0, 0, // src[10]
        ...ascii('@ALL'), 0, 0, 0, 0, 0, 0, // dst[10]
        7, // can
      ]);
    });

    test('9-character callsigns keep a terminating NUL', () {
      final bytes = M17StartParams(source: 'ABCDEFGHI', destination: 'W1AW/MM.1', can: 15).toBytes();
      expect(bytes.sublist(0, 10), [...ascii('ABCDEFGHI'), 0]);
      expect(bytes.sublist(10, 20), [...ascii('W1AW/MM.1'), 0]);
      expect(bytes[20], 15);
    });

    test('defaults to @ALL and CAN 0', () {
      final p = M17StartParams(source: 'N0CALL');
      expect(p.destination, '@ALL');
      expect(p.can, 0);
      expect(p.toBytes().sublist(10), [...ascii('@ALL'), 0, 0, 0, 0, 0, 0, 0]);
    });

    test('invalid parameters are refused before sending', () {
      expect(M17StartParams(source: '').validate(), isNotNull);
      expect(M17StartParams(source: 'OE1LBS', destination: 'BAD_DST').validate(), isNotNull);
      expect(M17StartParams(source: 'OE1LBS', can: 16).validate(), isNotNull);
      expect(M17StartParams(source: 'OE1LBS', can: -1).validate(), isNotNull);
      expect(() => M17StartParams(source: 'OE1LBS', can: 16).toBytes(), throwsArgumentError);
    });

    test('full frame on the wire matches the Python host tool', () async {
      // tools/hwtest/kv4p.py: frame(0x0B, struct.pack("<10s10sB", b"OE1LBS", b"@ALL", 0))
      final sent = <Uint8List>[];
      final sender = ProtocolSender((d) async => sent.add(d));
      await sender.sendM17Start(M17StartParams(source: 'OE1LBS'));
      expect(sent.single, [
        0xDE, 0xAD, 0xBE, 0xEF, 0x0B, 21, 0, //
        ...ascii('OE1LBS'), 0, 0, 0, 0, ...ascii('@ALL'), 0, 0, 0, 0, 0, 0, 0,
      ]);
    });
  });

  group('M17_VOICE / M17_END frames', () {
    test('VOICE carries n x 16 bytes, END has no parameters', () async {
      final sent = <Uint8List>[];
      final sender = ProtocolSender((d) async => sent.add(d));
      final payload = Uint8List.fromList(List.generate(16, (i) => i + 1));
      await sender.sendM17Voice(payload);
      await sender.sendM17Voice(Uint8List.fromList([...payload, ...payload]));
      await sender.sendM17End();
      expect(sent[0], [0xDE, 0xAD, 0xBE, 0xEF, 0x0C, 16, 0, ...payload]);
      expect(sent[1].sublist(4, 7), [0x0C, 32, 0]);
      expect(sent[1].length, 7 + 32);
      expect(sent[2], [0xDE, 0xAD, 0xBE, 0xEF, 0x0D, 0, 0]);
    });

    test('VOICE refuses lengths that are not a multiple of 16', () {
      final sender = ProtocolSender((d) async {});
      expect(() => sender.sendM17Voice(Uint8List(15)), throwsArgumentError);
      expect(() => sender.sendM17Voice(Uint8List(0)), throwsArgumentError);
    });

    test('command codes', () {
      expect(SendCommand.m17Start.value, 0x0B);
      expect(SendCommand.m17Voice.value, 0x0C);
      expect(SendCommand.m17End.value, 0x0D);
      expect(ReceiveCommand.m17TxDone.value, 0x0B);
      expect(ReceiveCommand.fromValue(0x0B), ReceiveCommand.m17TxDone);
    });
  });

  group('M17_TX_DONE', () {
    test('parses struct M17TxDone (7 bytes little-endian)', () {
      final done = M17TxDone.fromBytes(Uint8List.fromList([1, 0xFA, 0x00, 0x02, 0x00, 0x34, 0x12]));
      expect(done.ok, isTrue);
      expect(done.frames, 250);
      expect(done.underruns, 2);
      expect(done.dropped, 0x1234);
      expect(done.airTime, const Duration(seconds: 10));
    });

    test('ok = 0 (rejected) and extra trailing bytes', () {
      final done = M17TxDone.fromBytes(Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0xFF]));
      expect(done.ok, isFalse);
      expect(done.frames, 0);
    });

    test('too short is a FormatException', () {
      expect(() => M17TxDone.fromBytes(Uint8List(6)), throwsFormatException);
    });

    test('arrives through the frame parser as COMMAND_M17_TX_DONE', () {
      final got = <(ReceiveCommand, Uint8List)>[];
      final parser = FrameParser(onCommand: (c, p) => got.add((c, p)));
      // Noise, then the report split across two BLE notifications.
      parser.processBytes(Uint8List.fromList([0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x0B, 7, 0, 1, 0x7D]));
      parser.processBytes(Uint8List.fromList([0x00, 0x03, 0x00, 0x01, 0x00]));
      expect(got.single.$1, ReceiveCommand.m17TxDone);
      final done = M17TxDone.fromBytes(got.single.$2);
      expect((done.ok, done.frames, done.underruns, done.dropped), (true, 125, 3, 1));
    });
  });
}
