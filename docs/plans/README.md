# Planned work

Briefings for features that are planned but not started. Each one is written so a fresh session (or a
contributor) can pick it up without the history behind it.

| Briefing | Scope |
|---|---|
| [repeater-tools.md](repeater-tools.md) | CTCSS, repeater shift, 1750 Hz tone burst, DTMF send and decode |
| [sstv.md](sstv.md) | SSTV receive (ISS / ARISS on 145.800 MHz) and send |
| [m17-packet-and-baseband-rx.md](m17-packet-and-baseband-rx.md) | M17 packet mode (SMS), stream metadata, flat baseband RX, M17 RX |

## Shared rules

- Start with a baseline: `tools/hwtest/run_all.sh` (see `tools/hwtest/README.md` for the bench, the
  test frequency and the measured SA818/ESP32 quirks). Keep transmissions short, at low power, on the
  test frequency, never on the APRS frequency.
- Firmware changes bump the firmware version and add a protocol changelog entry in
  `microcontroller-src/kv4p_ht_esp32_wroom_32/readme.md`. Measurements go into `tools/hwtest/README.md`.
- Scratch files go into `.scratchpad/` (gitignored), not into the repository.
- Packages may be worked on in parallel, so the protocol IDs below are reserved per package. Use these
  instead of "the next free one" to avoid collisions when the branches meet.

## Reserved protocol IDs

Taken today: host commands `0x01`-`0x0D` and debug `0x70`-`0x74`; device reports `0x01`-`0x0B`, `0x44`,
`0x53`, `0x55` and debug `0x70`.

| Package | Host -> ESP32 | ESP32 -> host | Debug |
|---|---|---|---|
| Repeater tools | `0x0E` tone sequence (1750 Hz, DTMF) | `0x0C` tone sequence done | none |
| SSTV (only if TX synthesis moves to the firmware) | `0x0F`-`0x11` SSTV start / segments / end | `0x0D` SSTV TX done | `0x75` |
| M17 packet + baseband RX | `0x12` M17 packet TX, `0x13` RX mode | `0x0E` packet TX done, `0x0F`-`0x11` M17 RX (LSF, stream frame, packet) | `0x76` soft-symbol dump |
