# KV4P-HT iOS app (Flutter)

Flutter app that controls the KV4P-HT over Bluetooth Low Energy. It targets iOS (15.0+) for now;
Flutter could build it for Android later, but that has not been tried.

Features:

- **Voice:** FM receive and push-to-talk, 16 kHz Opus over BLE, frequency entry.
- **Memories:** channel memories with repeater offset and CTCSS tones (SQLite via drift).
- **APRS:** AFSK 1200 decoding of received audio in the app, position beacons (SmartBeaconing) and
  messages; transmitted frames are modulated by the firmware.
- **M17:** voice TX. Codec2 3200 encoding in the app (`packages/codec2_ffi`), framing and modulation in
  the firmware. M17 mode forces the 25 kHz channel and turns the SA818 filters off.

Requires firmware 19 or newer (see `../../microcontroller-src`).

## Build

```bash
flutter pub get
flutter test                      # unit tests (APRS fixtures, M17, Codec2 bit-exactness)
flutter build ios --no-codesign   # or open ios/Runner.xcworkspace in Xcode to sign and run
```

Run it on a real iPhone: BLE does not work in the simulator.

## Layout

| Path | Contents |
|---|---|
| `lib/ble/`, `lib/protocol/` | BLE transport, frame parser, command sender, radio state |
| `lib/audio/` | Opus encode/decode, microphone and playback |
| `lib/aprs/` | AFSK modem (ported from javAX25), AX.25, APRS parser and services |
| `lib/m17/` | M17 protocol, 16 to 8 kHz decimator, AGC, voice encoder, TX controller |
| `lib/features/` | screens: connection, voice, memories, APRS, M17, settings |
| `packages/codec2_ffi/` | Codec2 subset compiled by a Dart build hook (LGPL-2.1 sources in `third_party/`) |
| `test/` | unit tests and audio fixtures |

## Known issues

- The simulator build fails because `opus_flutter_ios` ships no arm64-simulator slice.
- `test/widget_test.dart` fails on a pending timer from `flutter_reactive_ble`.
