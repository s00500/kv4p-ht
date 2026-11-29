# KV4P-HT firmware (ESP32)

Firmware for the ESP32-WROOM-32 on the KV4P-HT board. It drives the SA818 FM module and talks to the
host app over BLE or USB serial. The protocol is documented in
[`kv4p_ht_esp32_wroom_32/readme.md`](kv4p_ht_esp32_wroom_32/readme.md).

What it does (firmware 19):

- FM voice: 16 kHz Opus in both directions (RX 20 ms frames at 24 kbps), TX jitter buffer and limiter.
- RX audio: ADC sampled at 128 kHz and decimated to 16 kHz (avoids the ESP32 I2S-ADC clock jitter).
- APRS: the host sends an AX.25 frame, the firmware generates the 1200 Bd AFSK itself.
- M17: voice stream TX. The host sends Codec2 3200 payloads, the firmware builds the frames with the
  vendored [libm17](lib/libm17) and shapes the 4FSK symbols, including an equaliser for the SA818's
  low-frequency roll-off.
- BLE and USB transports side by side; the host that last sent a valid frame is the active one.

## Build and flash

The project builds with [PlatformIO](https://platformio.org/) only. The Arduino IDE is no longer
supported: the build needs the local `lib/` folder and the flags in `platformio.ini`.

```bash
brew install platformio          # or: pip install platformio
cd microcontroller-src

pio run -e esp32dev              # debug build: logging and the 0x70-0x74 test commands
pio run -e esp32dev-release      # release build (-DRELEASE=1)

pio run -e esp32dev -t upload    # flash over USB (CP210x driver needed on some systems)
pio device monitor               # 115200 baud
```

In VS Code with the PlatformIO extension, open the `microcontroller-src` folder (the one with
`platformio.ini`), not the repository root.

## Layout

| Path | Contents |
|---|---|
| `kv4p_ht_esp32_wroom_32/` | firmware sources (`.ino` plus headers per subsystem) |
| `kv4p_ht_esp32_wroom_32/readme.md` | host protocol, commands and changelog |
| `lib/libm17/` | vendored libm17 1.4.3 (GPL-2.0-or-later) |
| `build_config/opus_scratch.h` | shrinks libopus' scratch area (forced include) |

## Testing on hardware

`tools/hwtest/` at the repository root has the hardware test harness (HackRF as the other station,
USB or BLE). Start any radio or audio change by running `tools/hwtest/run_all.sh` as a baseline; the
results and the measured SA818/ESP32 quirks are in `tools/hwtest/README.md`.
