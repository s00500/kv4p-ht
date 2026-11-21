import 'package:kv4p_ht/data/datasources/local/database.dart';
import 'package:kv4p_ht/data/models/radio_state.dart';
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
  await radio.setFilters(
    // Pre-/de-emphasis is on unless the user turned it off: it is standard for FM voice, and APRS
    // works either way (the app's demodulator handles both tilts, the firmware adjusts AFSK level).
    preEmphasis: (await db.getSetting('preEmphasis')) != 'false',
    highPass: (await db.getSetting('highPass')) == 'true',
    lowPass: (await db.getSetting('lowPass')) == 'true',
  );
  return version;
}
