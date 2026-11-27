import 'package:kv4p_ht/data/datasources/local/database.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_settings.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';

/// Handshake with a freshly connected radio and apply the user's saved settings.
///
/// CONFIG resets the SA818's filters on the firmware side, and the power level is part of CONFIG, so
/// both have to be (re)applied on every connect and reconnect. Returns null if the handshake failed.
Future<FirmwareVersion?> initializeRadio(AppDatabase db, RadioService radio) async {
  final highPower = (await db.getSetting('isHighPower')) != 'false';
  final version = await radio.initialize(isHighPower: highPower);
  if (version == null) return null;
  await radio.enableSMeter(true);
  // M17 mode (firmware 19+) sends GROUP with 25 kHz and the filters off. Set it before the filters
  // below so they go out once, in their final state.
  final m17 = (await db.getSetting(M17Settings.keyEnabled)) == 'true';
  await radio.setM17Mode(m17 && version.version >= M17Protocol.minFirmwareVersion, apply: false);
  await radio.setFilters(
    // Pre-/de-emphasis is on unless the user turned it off: it is standard for FM voice, and APRS
    // works either way (the app's demodulator handles both tilts, the firmware adjusts AFSK level).
    preEmphasis: (await db.getSetting('preEmphasis')) != 'false',
    highPass: (await db.getSetting('highPass')) == 'true',
    lowPass: (await db.getSetting('lowPass')) == 'true',
  );
  return version;
}
