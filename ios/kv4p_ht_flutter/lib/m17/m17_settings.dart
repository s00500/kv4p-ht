import 'package:kv4p_ht/data/datasources/local/database.dart';
import 'package:kv4p_ht/m17/m17_callsign.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';

/// Persisted M17 settings (key-value rows of the app settings table).
class M17Settings {
  static const String keyEnabled = 'm17_enabled';
  static const String keyCallsign = 'm17_callsign';
  static const String keyDestination = 'm17_destination';
  static const String keyCan = 'm17_can';

  /// The station callsign the APRS screen stores; M17 uses it until an own M17 callsign is set.
  static const String keyAprsCallsign = 'aprs_callsign';

  /// M17 mode switched on (it is in effect only with firmware 19+).
  final bool enabled;

  /// Own M17 callsign; empty means "use [aprsCallsign]".
  final String callsign;

  /// The APRS station callsign, the fallback for [callsign].
  final String aprsCallsign;

  final String destination;
  final int can;

  const M17Settings({
    this.enabled = false,
    this.callsign = '',
    this.aprsCallsign = '',
    this.destination = M17Callsign.defaultDestination,
    this.can = 0,
  });

  /// Source callsign for transmissions.
  String get effectiveCallsign => callsign.isNotEmpty ? callsign : aprsCallsign;

  /// Whether [effectiveCallsign] comes from the APRS setting.
  bool get usesAprsCallsign => callsign.isEmpty;

  M17StartParams get startParams =>
      M17StartParams(source: effectiveCallsign, destination: destination, can: can);

  /// Null if a transmission could start with these settings, otherwise what to fix.
  String? get problem {
    if (effectiveCallsign.isEmpty) return 'Set your callsign in Settings';
    return startParams.validate();
  }

  M17Settings copyWith({bool? enabled, String? callsign, String? aprsCallsign, String? destination, int? can}) =>
      M17Settings(
        enabled: enabled ?? this.enabled,
        callsign: callsign ?? this.callsign,
        aprsCallsign: aprsCallsign ?? this.aprsCallsign,
        destination: destination ?? this.destination,
        can: can ?? this.can,
      );

  static Future<M17Settings> load(AppDatabase db) async {
    final can = int.tryParse(await db.getSetting(keyCan) ?? '') ?? 0;
    final destination = M17Callsign.normalize(await db.getSetting(keyDestination) ?? '');
    return M17Settings(
      enabled: (await db.getSetting(keyEnabled)) == 'true',
      callsign: M17Callsign.normalize(await db.getSetting(keyCallsign) ?? ''),
      aprsCallsign: M17Callsign.normalize(await db.getSetting(keyAprsCallsign) ?? ''),
      destination: destination.isEmpty ? M17Callsign.defaultDestination : destination,
      can: can.clamp(0, M17Protocol.maxCan),
    );
  }
}
