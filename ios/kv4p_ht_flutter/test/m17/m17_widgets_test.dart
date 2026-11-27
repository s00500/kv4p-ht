// UI smoke tests: the voice screen's M17 panel and the M17 settings tiles, driven by the real
// M17TxController and RadioService over the fake BLE link.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kv4p_ht/features/m17/m17_providers.dart';
import 'package:kv4p_ht/features/m17/widgets/m17_panel.dart';
import 'package:kv4p_ht/features/m17/widgets/m17_settings_tiles.dart';
import 'package:kv4p_ht/m17/m17_callsign.dart';
import 'package:kv4p_ht/m17/m17_settings.dart';
import 'package:kv4p_ht/m17/m17_tx_controller.dart';
import 'package:kv4p_ht/protocol/radio_service.dart';
import 'package:kv4p_ht/providers/providers.dart';

import 'fakes.dart';

/// Settings without the on-disk database.
class FakeM17Settings extends M17SettingsNotifier {
  final M17Settings initial;
  FakeM17Settings(this.initial);

  M17Settings get _s => state.valueOrNull ?? initial;

  @override
  Future<M17Settings> build() async => initial;
  @override
  Future<M17Settings> reload() async => _s;
  @override
  Future<void> setEnabled(bool enabled) async => state = AsyncData(_s.copyWith(enabled: enabled));
  @override
  Future<String?> setCallsign(String input) async {
    final c = M17Callsign.normalize(input);
    final error = c.isEmpty ? null : M17Callsign.validateSource(c);
    if (error == null) state = AsyncData(_s.copyWith(callsign: c));
    return error;
  }

  @override
  Future<String?> setDestination(String input) async => null;
  @override
  Future<void> setCan(int can) async => state = AsyncData(_s.copyWith(can: can));
}

void main() {
  late FakeBle ble;
  late RadioService radio;
  late FakeMic mic;
  late M17TxController tx;

  Future<void> pumpWith(WidgetTester tester, Widget child,
      {int firmware = 19, M17Settings settings = const M17Settings(enabled: true, aprsCallsign: 'OE1LBS')}) async {
    ble = FakeBle(firmware: firmware);
    radio = RadioService(ble);
    mic = FakeMic();
    await tester.runAsync(() async {
      ble.receive(0x06);
      await radio.initialize();
      await radio.setM17Mode(settings.enabled && radio.supportsM17, apply: false);
      await radio.tuneToFrequency(145.4125);
    });
    tx = M17TxController(radio: radio, microphone: mic);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        radioServiceProvider.overrideWithValue(radio),
        m17TxControllerProvider.overrideWithValue(tx),
        m17SettingsProvider.overrideWith(() => FakeM17Settings(settings)),
      ],
      child: MaterialApp(home: Scaffold(body: ListView(children: [child]))),
    ));
    await tester.pumpAndSettle();
  }

  tearDown(() => tx.dispose());

  testWidgets('M17 panel follows a transmission from ready to the radio report', (tester) async {
    await pumpWith(tester, M17Panel(onOpenSettings: () {}));
    expect(find.text('FM'), findsOneWidget);
    expect(find.text('M17'), findsOneWidget);
    expect(find.text('OE1LBS → @ALL  CAN 0'), findsOneWidget);
    expect(find.text('Ready, hold PTT to transmit M17'), findsOneWidget);

    await tester.runAsync(() async {
      await tx.pttDown(M17Settings(aprsCallsign: 'OE1LBS').startParams);
      mic.push(Uint8List(640 * 2 * 10)); // 400 ms of silence
    });
    await tester.pump();
    expect(find.text('Transmitting 0.4 s'), findsOneWidget);

    await tester.runAsync(() => tx.pttUp());
    await tester.pump();
    expect(find.textContaining('Finishing'), findsOneWidget);

    await tester.runAsync(() async {
      ble.txDone(ok: true, frames: 10, underruns: 1);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.pump();
    expect(find.text('Sent 0.4 s: 10 frames, 1 underruns, 0 dropped'), findsOneWidget);
  });

  testWidgets('M17 panel with old firmware explains why M17 is unavailable', (tester) async {
    await pumpWith(tester, M17Panel(onOpenSettings: () {}), firmware: 18);
    expect(find.text('M17 needs radio firmware 19 or newer'), findsOneWidget);
    expect(find.textContaining('Ready'), findsNothing);
  });

  testWidgets('M17 panel asks for a callsign when none is set', (tester) async {
    await pumpWith(tester, M17Panel(onOpenSettings: () {}), settings: const M17Settings(enabled: true));
    expect(find.text('Set your callsign in Settings'), findsOneWidget);
  });

  testWidgets('settings tiles: APRS callsign fallback and validated callsign entry', (tester) async {
    await pumpWith(tester, const M17SettingsTiles());
    expect(find.text('M17 Mode'), findsOneWidget);
    expect(find.text('OE1LBS (APRS callsign)'), findsOneWidget);
    expect(find.text('@ALL (broadcast)'), findsOneWidget);

    await tester.tap(find.text('Callsign'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'oe1_x');
    await tester.pump();
    expect(find.text('OE1_X'), findsOneWidget); // uppercased as typed
    expect(find.text('Only A-Z, 0-9, space, - / . allowed'), findsOneWidget);
    final save = find.widgetWithText(TextButton, 'Save');
    expect(tester.widget<TextButton>(save).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'oe1lbs/p');
    await tester.pump();
    expect(tester.widget<TextButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('OE1LBS/P'), findsOneWidget);
  });
}
