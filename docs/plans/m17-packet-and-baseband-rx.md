# Briefing: M17 packet mode and flat baseband RX

Status: not started (written 2026-11-29). Read [README.md](README.md) first for the shared rules and the
reserved protocol IDs (host `0x12`-`0x13`, reports `0x0E`-`0x11`, debug `0x76`).

## Goal

- **Part A, M17 packet TX:** text messages (SMS) from the app to a callsign or broadcast, and text/GNSS
  metadata inside voice streams.
- **Part B, flat baseband RX:** a receive path that gives the firmware clean discriminator samples
  without Opus, then **M17 RX** on top of it: callsigns, voice (Codec2 3200 decoded in the app) and
  packets. Design the baseband path so other baseband modes (e.g. 9600 Bd G3RUH packet) can plug in later.

## What exists today

- **M17 stream TX (firmware 19), validated on air** and with m17-cxx-demod. `m17_tx.h`: libm17 framing
  (LSF, LICH, convolutional code, puncturing, interleaving, randomising), RRC-shaped 4FSK at 4800 Bd into
  the 16 kHz PDM output (48 kHz virtual grid, decimated by 3), `M17Equalizer` compensating the SA818's
  ~30 Hz 4th-order TX high-pass, 1.28 s preamble for the SA818 TX audio mute, payload queue. Commands
  `0x0B`-`0x0D`, report `0x0B` (see the firmware `readme.md`).
- **libm17 1.4.3** vendored in `microcontroller-src/lib/libm17`. It already has packet support
  (`conv_encode_packet_frame`, `SYNC_PKT`, `pkt_sync_symbols`) and the RX side (`decode_pkt_frame`,
  Viterbi contexts, LSF decoding).
- **App:** `lib/m17/` (protocol, AGC, voice encoder, TX controller), `lib/features/m17/` UI,
  `packages/codec2_ffi` (Codec2 encode and decode, bit-exact against c2enc).
- **Test tools:** `tools/hwtest/m17.py` (spec-based receiver plus `modulate()` and `make_lsf()`, so it can
  also generate test signals), `m17_tx_test.py`, `m17_listen.py` (HackRF listener), `m17_interop_test.py`
  (needs codec2 1.2 and m17-cxx-demod built in `.scratchpad/`; rebuild them if they are gone).
- **OnAir** (on-air.dev, a free receive-only SDR app with HackRF support) decodes M17 including text
  messages and positions, so it can serve as an independent decoder for Part A.

## Part A: M17 packet mode and metadata

1. Check which M17 spec version libm17 1.4.3 and our stream TX implement (the LSF TYPE field changed
   between spec versions), and which version m17-cxx-demod and OnAir expect. Settle this first.
2. Firmware command `0x12`: destination, source, packet type and payload. The firmware builds the LSF
   with the packet flag, the packet frames (25 data bytes each, last-frame flag and counter, CRC) and the
   EoT, reusing the preamble and the equaliser. Report `0x0E` when done.
3. App: compose and send SMS (type `0x05`), a sent-messages list, retries off by default.
4. Stream metadata: text and GNSS position in the LSF META field of voice streams (settings in the M17
   screen, position from the phone).
5. Verify with `tools/hwtest/m17.py` (extend its receiver for packet frames), m17-cxx-demod and OnAir.

## Part B: flat baseband RX

1. **Measure the SA818 RX side first.** With `SETFILTER` off: discriminator response from ~10 Hz to
   ~6 kHz (HackRF transmits tones at a known deviation; write `rx_freqresp.py`, the RX counterpart of
   `tx_freqresp.py`), low-frequency roll-off, level and ADC headroom, behaviour of the squelch pin. The
   raw ADC debug commands (`0x70`/`0x71`) bypass Opus for this.
2. **Tap point.** In `rxAudio.h`, after the 128 kHz -> 16 kHz decimation and before DC removal, gain and
   the squelch mute. In baseband mode, stop the Opus encoder task (it takes about 2/3 of core 0) and
   bypass the squelch mute. Command `0x13` switches between Opus audio and baseband mode.
3. **M17 demodulator on the ESP32.** RRC matched filter (same taps as TX), DC and frequency-offset removal
   (the SA818 carrier is off by tens of Hz), symbol timing recovery, sync word detection (LSF, stream,
   packet, EoT), soft symbols into libm17's decoders. If the measured RX roll-off closes the eye, add an
   RX equaliser like `M17Equalizer`.
4. **Reports to the host:** `0x0F` LSF (source, destination, type, META), `0x10` stream frame (frame
   number, 16-byte Codec2 payload, quality), `0x11` packet (complete payload after CRC). Debug `0x76`
   dumps soft symbols for offline analysis.
5. **App:** Codec2 3200 decode and playback, callsign and META display, an SMS inbox.

Why decode on the ESP32 and not in the app: it mirrors the TX split (the apps only need Codec2), and BLE
carries a few hundred bytes per second instead of a 38 kbit/s soft-symbol stream. Keep the debug dump so
the app-side option stays possible.

## Tests

- The HackRF transmits M17 reference signals (`m17.py modulate()` + `sdr.fm_modulate` + `sdr.transmit`, or
  m17-mod) into the KV4P at a sweep of levels: LSF decode rate, payload BER and packet success against
  level, compared with analog FM sensitivity at the same levels.
- Loopback between two radios if a second M17 station is available; OnAir as a cross-check for TX.

## Done when

SMS from the app decodes in m17-cxx-demod and OnAir; voice streams carry text/GNSS META; the RX
response measurement is in `tools/hwtest/README.md`; the KV4P decodes M17 voice and SMS from HackRF test
signals with BER and sensitivity numbers recorded; the app plays received M17 voice and shows callsigns
and messages.
