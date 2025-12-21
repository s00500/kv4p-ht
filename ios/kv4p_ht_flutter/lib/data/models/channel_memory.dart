import 'package:kv4p_ht/core/constants/radio_constants.dart';

/// Channel memory entity for storing radio frequencies
class ChannelMemory {
  final int? memoryId;
  final String name;
  final String frequency; // Format: "xxx.xxxx"
  final OffsetDirection offset;
  final String txTone;
  final String rxTone;
  final String? group;
  final int offsetKhz;
  final bool skipDuringScan;

  const ChannelMemory({
    this.memoryId,
    required this.name,
    required this.frequency,
    this.offset = OffsetDirection.none,
    this.txTone = 'None',
    this.rxTone = 'None',
    this.group,
    this.offsetKhz = 600,
    this.skipDuringScan = false,
  });

  /// Parse frequency, handling comma as decimal separator (iOS locale issue)
  double get _parsedFrequency {
    final normalized = frequency.replaceAll(',', '.');
    return double.tryParse(normalized) ?? RadioConstants.defaultFrequency;
  }

  /// Get TX frequency based on offset
  double get txFrequency {
    final freq = _parsedFrequency;
    switch (offset) {
      case OffsetDirection.none:
        return freq;
      case OffsetDirection.down:
        return freq - (offsetKhz / 1000.0);
      case OffsetDirection.up:
        return freq + (offsetKhz / 1000.0);
    }
  }

  /// Get RX frequency (always the displayed frequency)
  double get rxFrequency {
    return _parsedFrequency;
  }

  ChannelMemory copyWith({
    int? memoryId,
    String? name,
    String? frequency,
    OffsetDirection? offset,
    String? txTone,
    String? rxTone,
    String? group,
    int? offsetKhz,
    bool? skipDuringScan,
  }) {
    return ChannelMemory(
      memoryId: memoryId ?? this.memoryId,
      name: name ?? this.name,
      frequency: frequency ?? this.frequency,
      offset: offset ?? this.offset,
      txTone: txTone ?? this.txTone,
      rxTone: rxTone ?? this.rxTone,
      group: group ?? this.group,
      offsetKhz: offsetKhz ?? this.offsetKhz,
      skipDuringScan: skipDuringScan ?? this.skipDuringScan,
    );
  }

  @override
  String toString() => 'ChannelMemory(name: $name, frequency: $frequency)';
}
