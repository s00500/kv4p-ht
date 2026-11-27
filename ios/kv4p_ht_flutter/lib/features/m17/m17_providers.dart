import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/m17/m17_callsign.dart';
import 'package:kv4p_ht/m17/m17_protocol.dart';
import 'package:kv4p_ht/m17/m17_settings.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// Persisted M17 settings. Changing [M17Settings.enabled] also switches the radio's M17 mode.
final m17SettingsProvider =
    AsyncNotifierProvider<M17SettingsNotifier, M17Settings>(M17SettingsNotifier.new);

class M17SettingsNotifier extends AsyncNotifier<M17Settings> {
  @override
  Future<M17Settings> build() => M17Settings.load(ref.read(databaseProvider));

  M17Settings get _current => state.valueOrNull ?? const M17Settings();

  /// Re-reads the settings (e.g. after the APRS callsign was changed on the APRS screen).
  Future<M17Settings> reload() async {
    final settings = await M17Settings.load(ref.read(databaseProvider));
    state = AsyncData(settings);
    return settings;
  }

  Future<void> setEnabled(bool enabled) async {
    await ref.read(databaseProvider).setSetting(M17Settings.keyEnabled, enabled.toString());
    state = AsyncData(_current.copyWith(enabled: enabled));
    final radio = ref.read(radioServiceProvider);
    await radio.setM17Mode(enabled && radio.supportsM17);
  }

  /// Saves the own callsign; an empty one means "use the APRS callsign". Returns an error message
  /// (and saves nothing) if it is not a valid M17 callsign.
  Future<String?> setCallsign(String input) async {
    final callsign = M17Callsign.normalize(input);
    if (callsign.isNotEmpty) {
      final error = M17Callsign.validateSource(callsign);
      if (error != null) return error;
    }
    await ref.read(databaseProvider).setSetting(M17Settings.keyCallsign, callsign);
    state = AsyncData(_current.copyWith(callsign: callsign));
    return null;
  }

  /// Saves the destination; empty resets it to @ALL. Returns an error message if it is invalid.
  Future<String?> setDestination(String input) async {
    var destination = M17Callsign.normalize(input);
    if (destination.isEmpty) destination = M17Callsign.defaultDestination;
    final error = M17Callsign.validateDestination(destination);
    if (error != null) return error;
    await ref.read(databaseProvider).setSetting(M17Settings.keyDestination, destination);
    state = AsyncData(_current.copyWith(destination: destination));
    return null;
  }

  Future<void> setCan(int can) async {
    final value = can.clamp(0, M17Protocol.maxCan);
    await ref.read(databaseProvider).setSetting(M17Settings.keyCan, value.toString());
    state = AsyncData(_current.copyWith(can: value));
  }
}

/// M17 mode in effect: switched on and supported by the connected radio (firmware 19+).
final m17ActiveProvider = Provider<bool>((ref) {
  final enabled = ref.watch(m17SettingsProvider).valueOrNull?.enabled ?? false;
  return enabled && ref.watch(m17SupportedProvider);
});

/// Whether the connected radio's firmware implements M17 TX.
final m17SupportedProvider = Provider<bool>((ref) {
  final radio = ref.watch(radioServiceProvider);
  // The version stream only emits on (re)connect; the service has the current value otherwise.
  final version = ref.watch(firmwareVersionProvider).valueOrNull ?? radio.firmwareVersion;
  return (version?.version ?? 0) >= M17Protocol.minFirmwareVersion;
});

/// The M17 transmit flow, app-wide (like the APRS services) so a transmission that is finishing is not
/// cut off when the screen changes.
final m17TxControllerProvider = Provider<M17TxController>((ref) {
  final controller = M17TxController(
    radio: ref.watch(radioServiceProvider),
    microphone: ref.watch(audioServiceProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// Current M17 TX status, starting with the controller's present state.
final m17TxStatusProvider = StreamProvider<M17TxStatus>((ref) async* {
  final controller = ref.watch(m17TxControllerProvider);
  yield controller.status;
  yield* controller.statusStream;
});
