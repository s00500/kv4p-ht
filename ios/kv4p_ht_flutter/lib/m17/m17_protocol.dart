import 'dart:typed_data';

import 'package:kv4p_ht/m17/m17_callsign.dart';

/// M17 voice TX over the KV4P-HT protocol (firmware 19, see microcontroller-src readme,
/// "COMMAND_HOST_M17_START / _VOICE / _END Parameters").
///
/// The app encodes the voice (Codec2 3200) and sends 16-byte stream payloads; the ESP32 builds the M17
/// frames (LSF, LICH, FEC, interleaving) and the 4FSK waveform.
class M17Protocol {
  M17Protocol._();

  /// First firmware version with M17 TX.
  static const int minFirmwareVersion = 19;

  /// One stream payload: two 8-byte Codec2 3200 frames.
  static const int payloadBytes = 16;

  /// Audio per payload.
  static const Duration payloadDuration = Duration(milliseconds: 40);

  /// 8 kHz samples per payload (2 x 160).
  static const int samplesPerPayload = 320;

  /// Size of each NUL-padded callsign field in M17Start.
  static const int callsignFieldBytes = 10;

  /// sizeof(M17Start): src[10] + dst[10] + can.
  static const int startParamBytes = 2 * callsignFieldBytes + 1;

  /// sizeof(M17TxDone): ok + frames + underruns + dropped.
  static const int txDoneParamBytes = 7;

  static const int maxCan = 15;

  /// The firmware queues up to 2.56 s of payloads; the preamble before the first voice frame is 1.28 s.
  static const Duration radioQueue = Duration(milliseconds: 2560);
  static const Duration preamble = Duration(milliseconds: 1280);
}

/// Parameters of COMMAND_HOST_M17_START (struct M17Start, 21 bytes).
class M17StartParams {
  /// Normalized (trimmed, uppercase) source callsign.
  final String source;

  /// Normalized destination, [M17Callsign.broadcast] by default.
  final String destination;

  /// Channel access number 0..15.
  final int can;

  M17StartParams({
    required String source,
    String destination = M17Callsign.defaultDestination,
    this.can = 0,
  })  : source = M17Callsign.normalize(source),
        destination = M17Callsign.normalize(destination);

  /// Null if the parameters are valid, otherwise a message for the UI.
  String? validate() {
    final src = M17Callsign.validateSource(source);
    if (src != null) return 'Callsign: $src';
    final dst = M17Callsign.validateDestination(destination);
    if (dst != null) return 'Destination: $dst';
    if (can < 0 || can > M17Protocol.maxCan) return 'CAN must be 0 to ${M17Protocol.maxCan}';
    return null;
  }

  /// The packed struct: char src[10], char dst[10] (ASCII, NUL padded), uint8 can.
  /// Throws [ArgumentError] if [validate] fails.
  Uint8List toBytes() {
    final error = validate();
    if (error != null) throw ArgumentError(error);
    final out = Uint8List(M17Protocol.startParamBytes); // zero filled = NUL padding
    out.setRange(0, source.length, source.codeUnits);
    out.setRange(M17Protocol.callsignFieldBytes, M17Protocol.callsignFieldBytes + destination.length,
        destination.codeUnits);
    out[2 * M17Protocol.callsignFieldBytes] = can;
    return out;
  }

  @override
  String toString() => '$source -> $destination, CAN $can';
}

/// COMMAND_M17_TX_DONE (struct M17TxDone, 7 bytes little-endian), sent when an M17 transmission has
/// ended or when M17_START was rejected (ok = false).
class M17TxDone {
  /// False: START rejected (bad callsign/CAN, already transmitting) or the stream was aborted (STOP,
  /// host disconnected, runaway timer).
  final bool ok;

  /// Stream frames sent (40 ms each).
  final int frames;

  /// Frames the radio filled with Codec2 silence because a payload was late.
  final int underruns;

  /// Payloads the radio dropped because its queue was full.
  final int dropped;

  const M17TxDone({
    required this.ok,
    required this.frames,
    required this.underruns,
    required this.dropped,
  });

  /// Parses the report parameters. Throws [FormatException] if there are fewer than 7 bytes; extra
  /// bytes (a later firmware extending the struct) are ignored.
  factory M17TxDone.fromBytes(Uint8List params) {
    if (params.length < M17Protocol.txDoneParamBytes) {
      throw FormatException('M17_TX_DONE needs ${M17Protocol.txDoneParamBytes} bytes, got ${params.length}');
    }
    final bd = ByteData.sublistView(params);
    return M17TxDone(
      ok: bd.getUint8(0) != 0,
      frames: bd.getUint16(1, Endian.little),
      underruns: bd.getUint16(3, Endian.little),
      dropped: bd.getUint16(5, Endian.little),
    );
  }

  /// Voice time on air.
  Duration get airTime => M17Protocol.payloadDuration * frames;

  @override
  String toString() => 'M17TxDone(ok: $ok, frames: $frames, underruns: $underruns, dropped: $dropped)';
}
