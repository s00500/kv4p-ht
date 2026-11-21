import 'package:kv4p_ht/core/constants/protocol_constants.dart';

/// Radio operating mode
enum RadioMode {
  stopped,
  rx,
  tx,
  scan,
}

/// BLE connection status
enum BleConnectionStatus {
  disconnected,
  scanning,
  connecting,
  connected,
  error,
}

/// Firmware version information from VERSION command
class FirmwareVersion {
  final int version;
  final bool radioModuleFound;
  final int windowSize;
  final RfModuleType rfModuleType;
  final bool hasHighLow;
  final bool hasPhysicalPtt;

  const FirmwareVersion({
    required this.version,
    required this.radioModuleFound,
    required this.windowSize,
    required this.rfModuleType,
    required this.hasHighLow,
    required this.hasPhysicalPtt,
  });

  factory FirmwareVersion.fromBytes(List<int> bytes) {
    // Packed struct from protocol.h: ver(2) + radioStatus(1) + windowSize(4) +
    // rfModuleType(4, a C enum) + features(1) = 12 bytes, little-endian.
    // (features used to be read from byte 8, which is part of rfModuleType,
    // so High/Low power and physical PTT were never detected.)
    if (bytes.length < 12) {
      throw ArgumentError('VERSION response must be 12 bytes, got ${bytes.length}');
    }

    // Parse little-endian values
    final version = bytes[0] | (bytes[1] << 8);
    final radioStatus = String.fromCharCode(bytes[2]);
    final windowSize = bytes[3] |
        (bytes[4] << 8) |
        (bytes[5] << 16) |
        (bytes[6] << 24);
    final rfModuleType = RfModuleType.fromValue(
        bytes[7] | (bytes[8] << 8) | (bytes[9] << 16) | (bytes[10] << 24));
    final features = bytes[11];

    return FirmwareVersion(
      version: version,
      radioModuleFound: radioStatus == 'f',
      windowSize: windowSize,
      rfModuleType: rfModuleType,
      hasHighLow: (features & ProtocolConstants.featureHasHl) != 0,
      hasPhysicalPtt: (features & ProtocolConstants.featureHasPhyPtt) != 0,
    );
  }

  @override
  String toString() =>
      'FirmwareVersion(v$version, ${rfModuleType.name}, window: $windowSize)';
}

/// Group configuration sent to radio
class RadioGroup {
  final int bandwidth; // 0 = 12.5kHz, 1 = 25kHz
  final double txFreq;
  final double rxFreq;
  final int ctcssTx; // Tone code index
  final int squelch;
  final int ctcssRx; // Tone code index

  const RadioGroup({
    required this.bandwidth,
    required this.txFreq,
    required this.rxFreq,
    required this.ctcssTx,
    required this.squelch,
    required this.ctcssRx,
  });

  @override
  String toString() =>
      'RadioGroup(tx: $txFreq, rx: $rxFreq, sq: $squelch)';
}

/// App settings stored locally
class AppSettings {
  final String? callsign;
  final int squelch;
  final int bandwidth;
  final bool isHighPower;
  final bool preEmphasis;
  final bool highPass;
  final bool lowPass;
  final double minTxFreq2m;
  final double maxTxFreq2m;
  final double minTxFreq70cm;
  final double maxTxFreq70cm;
  final String? lastFrequency;
  final int? lastMemoryId;
  final String? lastGroup;

  const AppSettings({
    this.callsign,
    this.squelch = 4,
    this.bandwidth = 1,
    this.isHighPower = true,
    this.preEmphasis = false,
    this.highPass = false,
    this.lowPass = false,
    this.minTxFreq2m = 144.0,
    this.maxTxFreq2m = 148.0,
    this.minTxFreq70cm = 420.0,
    this.maxTxFreq70cm = 450.0,
    this.lastFrequency,
    this.lastMemoryId,
    this.lastGroup,
  });

  AppSettings copyWith({
    String? callsign,
    int? squelch,
    int? bandwidth,
    bool? isHighPower,
    bool? preEmphasis,
    bool? highPass,
    bool? lowPass,
    double? minTxFreq2m,
    double? maxTxFreq2m,
    double? minTxFreq70cm,
    double? maxTxFreq70cm,
    String? lastFrequency,
    int? lastMemoryId,
    String? lastGroup,
  }) {
    return AppSettings(
      callsign: callsign ?? this.callsign,
      squelch: squelch ?? this.squelch,
      bandwidth: bandwidth ?? this.bandwidth,
      isHighPower: isHighPower ?? this.isHighPower,
      preEmphasis: preEmphasis ?? this.preEmphasis,
      highPass: highPass ?? this.highPass,
      lowPass: lowPass ?? this.lowPass,
      minTxFreq2m: minTxFreq2m ?? this.minTxFreq2m,
      maxTxFreq2m: maxTxFreq2m ?? this.maxTxFreq2m,
      minTxFreq70cm: minTxFreq70cm ?? this.minTxFreq70cm,
      maxTxFreq70cm: maxTxFreq70cm ?? this.maxTxFreq70cm,
      lastFrequency: lastFrequency ?? this.lastFrequency,
      lastMemoryId: lastMemoryId ?? this.lastMemoryId,
      lastGroup: lastGroup ?? this.lastGroup,
    );
  }
}
