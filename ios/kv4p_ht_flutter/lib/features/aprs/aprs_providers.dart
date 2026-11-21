import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kv4p_ht/aprs/aprs.dart';
import 'package:kv4p_ht/providers/providers.dart';

/// APRS services live for the app's lifetime (not the APRS screen's), so
/// reception, auto-acks, message retries and beacons keep running while the
/// user is on another screen.
final aprsServiceProvider = Provider<AprsService>((ref) {
  final service = AprsService(
    audioService: ref.watch(audioServiceProvider),
    radioService: ref.watch(radioServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Settings key for the persisted APRS message number sequence
const aprsMessageSequenceSetting = 'aprs_msg_seq';

final aprsMessageServiceProvider = Provider<AprsMessageService>((ref) {
  final db = ref.watch(databaseProvider);
  final service = AprsMessageService.forAprsService(
    ref.watch(aprsServiceProvider),
    onSequenceChanged: (sequence) =>
        db.setSetting(aprsMessageSequenceSetting, sequence.toString()),
  );
  ref.onDispose(service.dispose);
  return service;
});

final aprsBeaconServiceProvider = Provider<BeaconService>((ref) {
  final service = BeaconService(ref.watch(aprsServiceProvider));
  ref.onDispose(service.dispose);
  return service;
});
