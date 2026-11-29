# Briefing: repeater tools (CTCSS, shift, 1750 Hz, DTMF)

Status: not started (written 2026-11-29). Read [README.md](README.md) first for the shared rules and the
reserved protocol IDs (`0x0E` host command, `0x0C` report).

## Goal

Make the KV4P-HT and the iOS app a complete repeater radio: working CTCSS encode and tone squelch,
repeater shift in memories and in VFO mode, a 1750 Hz tone burst (many European repeaters, including
in Austria, still open on it), DTMF send for repeater, AllStar and EchoLink control, and DTMF decoding of
received audio.

## What exists today

Firmware (`microcontroller-src/kv4p_ht_esp32_wroom_32/`):
- `COMMAND_HOST_GROUP` (0x03) carries `Group { bw, freq_tx, freq_rx, ctcss_tx, squelch, ctcss_rx }`
  (`protocol.h`). The `.ino` passes it to `DRA818::group()`, which sends `AT+DMOSETGROUP`. The library
  takes the tone as a `uint8_t` code, so only the SA818's 38 CTCSS tones work, no DCS.
- No DTMF and no 1750 Hz generator. The debug-only `COMMAND_HOST_DEBUG_TONE` (0x74, `m17ToneStart()` in
  `m17_tx.h`) already plays two tones straight into the TX output and is a good starting point.
- TX timing: the SA818 passes no TX audio for 0.55-0.9 s after PTT and then fades it in, and it delays
  audio (hence the TX hold-back and the 120 ms tail in `txAudio.h`). Anything sent right after PTT is lost
  unless it waits for that window.

iOS app (`ios/kv4p_ht_flutter/lib/`):
- `data/models/channel_memory.dart`: memories have `offset` (none / plus / minus), `offsetKhz`
  (default 600), `txTone`, `rxTone`; `txFrequency` applies the offset.
- `protocol/radio_service.dart`: `tuneToMemory()` sends the shifted TX frequency and the tone indices
  (`CtcssTones` in `core/constants/radio_constants.dart`). `tuneToFrequency()` (VFO) reuses the last
  tones but has no shift.
- Memories UI in `features/memories/`, VFO and memory list in `features/voice/`.
- None of this has been checked on air.

## Work items

1. **Verify CTCSS and shift on air.** With the HackRF: TX frequency and shift sign per memory, CTCSS
   frequency and deviation for a few tones, narrow and wide. Check the `CtcssTones` order against the
   SA818 code table (codes 1-38). RX tone squelch: the HackRF sends FM with the right tone, a wrong tone
   and no tone; squelch must open only on the right one.
2. **Shift in VFO mode.** Offset direction and size in VFO, a reverse function (listen on the input),
   and band defaults (2 m: 600 kHz; 70 cm: 7.6 MHz in IARU Region 1, 5 MHz in the US) chosen by the RF
   module type the firmware reports.
3. **Tone sequence command (firmware).** One release command (`0x0E`) that plays a list of segments
   `{ f1_hz, f2_hz (0 = single tone), duration_ms, level }` straight into the TX output, keying the radio
   if needed and waiting until the SA818 passes audio. Report `0x0C` when done. Generate in the firmware
   (like the AFSK and M17 generators), not through Opus. Mute the microphone audio while tones play.
4. **1750 Hz tone burst.** Button on the voice screen, optional "send on PTT" per memory, configurable
   length (start with 0.5-1 s). Measure the deviation and pick a level a repeater detects reliably without
   over-deviating.
5. **DTMF send.** Keypad on the voice screen. Standard pairs (697/770/852/941 x 1209/1336/1477/1633 Hz),
   default 100 ms tone / 100 ms gap, both while PTT is held and as a keyed sequence. Check the twist with the
   SA818 pre-emphasis on and off.
6. **DTMF decode.** Goertzel detector on `AudioService.decodedPcmStream` (16 kHz RX PCM after Opus, the
   same tap the APRS demodulator uses). Show the decoded digits. Test it against Opus-processed fixtures.

Optional, if time allows: DCS (the SA818 accepts DCS codes such as `023N` in the tone field, which needs a
`Group` extension and a protocol bump), finding an unknown repeater tone from RX audio (check first whether
CTCSS survives the SA818 RX filters), and importing a repeater list (CHIRP CSV).

## Tests

- New `tools/hwtest/repeater_test.py`: shift and CTCSS measurement from HackRF captures, 1750 Hz
  frequency and level, DTMF decoded by an independent decoder (`multimon-ng -a DTMF`), tone squelch with
  HackRF-generated signals.
- App unit tests for the Goertzel detector, including fixtures run through the libopus shim with the
  ESP32 encoder settings (`tools/hwtest/opus_shim.c`).
- Do not key up on a real repeater without asking the user first.

## Done when

Shift and CTCSS are measured correct on air; tone squelch opens only on the right tone; 1750 Hz and
DTMF from the app decode reliably (`multimon-ng`, and by ear on a repeater if the user agrees); DTMF
received over the air shows up in the app; the protocol readme and `tools/hwtest/README.md` are updated.
