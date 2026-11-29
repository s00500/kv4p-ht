# KV4P-HT fork: reworked firmware and iOS app

> [!IMPORTANT]
> This is an independent fork of [VanceVagell/kv4p-ht](https://github.com/VanceVagell/kv4p-ht), the open
> source handheld ham radio by Vance Vagell (KV4P) and contributors. It is not affiliated with or supported
> by the upstream project, so please don't take questions about this fork to the upstream issue tracker or
> Discord. The fork branched off upstream at `d63e98d` (2025-12-03) and has diverged a lot since.

The hardware is unchanged: it is the KV4P-HT board with an ESP32 and an SA818 FM module. For the PCB,
the 3D-printed case, buying or building one and the original Android app, see the upstream repository
and [kv4p.com](https://kv4p.com).

## What this fork changes

| Area | Upstream (at the fork point) | This fork |
|---|---|---|
| Host app | Android (Java, USB serial) | iOS app in Flutter over BLE (`ios/kv4p_ht_flutter`) |
| Firmware build | Arduino IDE or PlatformIO | PlatformIO only |
| Transport | USB serial | BLE and USB serial side by side |
| Audio | 48 kHz audio path | 16 kHz Opus; RX ADC sampled at 128 kHz and decimated (fixes ESP32 ADC clock jitter) |
| APRS | AFSK generated in the app | AFSK generated in the firmware from the host's AX.25 frame |
| Digital voice | none | M17 voice TX (Codec2 3200 in the app, framing and 4FSK in the firmware) |
| Testing | compile-only CI | hardware test harness with a HackRF as the other station (`tools/hwtest`) |

The host protocol (version 2.4, firmware 19) is documented in
[`microcontroller-src/kv4p_ht_esp32_wroom_32/readme.md`](microcontroller-src/kv4p_ht_esp32_wroom_32/readme.md).
It still accepts upstream's command set over USB, but the upstream Android app has not been tested
against this firmware.

Status: experimental. M17 TX is verified on air and against third-party decoders; M17 receive is not
implemented yet.

## Repository layout

| Path | Contents |
|---|---|
| [`microcontroller-src/`](microcontroller-src/README.md) | ESP32 firmware (PlatformIO) and the vendored libm17 |
| [`ios/kv4p_ht_flutter/`](ios/kv4p_ht_flutter/README.md) | Flutter app (iOS), including the Codec2 FFI package |
| [`tools/hwtest/`](tools/hwtest/README.md) | hardware test harness and measurement results |
| [`docs/plans/`](docs/plans) | briefings for planned features |
| `artwork/` | KV4P-HT logo and icon sources from upstream |

## Transmitting

The radio and the test harness transmit. You need an amateur radio licence and must stay within your
licence's bands, power and modes. The test tools key at low power for a few seconds at a time; check the
frequency they use (`tools/hwtest/README.md`) before running them.

## Licence

GPL-3.0, like upstream (see [`LICENSE`](LICENSE)). Third-party code and its licences are listed in
[`other-licenses.txt`](other-licenses.txt). Source files keep their upstream headers; the changes made in
this fork are recorded in the git history.
