# Briefing: SSTV receive and send

Status: not started (written 2026-11-29). Read [README.md](README.md) first for the shared rules and the
reserved protocol IDs (`0x0F`-`0x11`, report `0x0D`, debug `0x75`, needed only if TX synthesis moves to
the firmware).

## Goal

1. **Receive** slow-scan TV in the app, first of all the ISS during ARISS SSTV events (145.800 MHz FM,
   usually PD120), then terrestrial 2 m FM SSTV. Live line-by-line display, automatic mode detection
   (VIS code), slant correction, saved and shareable images.
2. **Send** an image from the phone: pick, crop to the mode's resolution, add a callsign overlay (station
   ID), transmit. Start with Robot36 (36 s), then PD120 and Martin M1 or Scottie S1.

SSTV is an audio-subcarrier mode (sync 1200 Hz, black 1500 Hz, white 2300 Hz, VIS tones 1100/1300 Hz),
so it uses the normal FM audio path. No baseband access is needed.

## Audio paths today

- **RX:** SA818 audio -> ADC at 128 kHz -> decimated to 16 kHz -> DC removal, gain, squelch mute -> Opus
  (20 ms frames, 24 kbps, VOIP, SIGNAL_VOICE, VBR) -> BLE -> app. In the app,
  `AudioService.decodedPcmStream` (`lib/audio/audio_service.dart`) delivers 16 kHz `Int16List`; the APRS
  demodulator taps it in `lib/aprs/services/aprs_service.dart`. An SSTV decoder taps the same stream.
- **TX:** microphone -> Opus -> `COMMAND_HOST_TX_AUDIO` -> jitter buffer -> limiter -> PDM. Generated
  signals (APRS AFSK in `afsk_modulator.h`, M17 in `m17_tx.h`) bypass Opus: the host sends compact data
  and the firmware synthesises the waveform.

## Key risk: Opus

Opus at 24 kbps in voice mode is not a waveform codec. For AFSK it needed at least 20-24 kbps (3% tone
errors at 16 kbps, see `tools/hwtest/README.md`). SSTV carries pixel brightness as instantaneous
frequency, so codec artefacts show up as pixel noise and smearing. Measure this before building anything:

- **Phase 0:** generate reference SSTV audio (e.g. the `pysstv` Python package), run it through the
  libopus shim with the ESP32 encoder settings (`tools/hwtest/opus_shim.c`, built by `kv4p.py`) at 24, 32
  and 48 kbps, decode with an independent decoder, and compare images (PSNR against the source). The debug
  command `0x72` changes the ESP32's Opus bitrate and complexity for a live check.
- If 24 kbps is not good enough, the options are, in order: a higher RX bitrate while SSTV is active; then
  an ESP32-side subcarrier frequency stream (FM-demodulate 1-2.5 kHz on the ESP32 and send the frequency
  track instead of audio).

For TX, two designs:
- **A:** the app renders the SSTV audio and sends it as normal TX audio (Opus). This is the simplest, if
  Phase 0 shows the TX direction survives Opus.
- **B:** the app sends tone segments (frequency, duration) or a per-pixel frequency track, and the
  firmware runs a phase-continuous oscillator into the PDM output, like the AFSK modulator. That gives
  exact timing, no codec artefacts, and little BLE traffic. It uses the reserved `0x0F`-`0x11` / `0x0D`.

## Decoder notes

- FM demodulation of the subcarrier (Hilbert or quadrature mixer at ~1900 Hz, then phase difference),
  sync pulse detection, line timing PLL, slant correction (phone/ESP32 sample clock offsets), VIS decoding.
- Modes: Robot36 and Robot72 (YUV), PD90/PD120/PD180 (YCrCb, used by ARISS), Martin M1/M2, Scottie S1/S2/DX
  (GBR).
- Reference implementations to study: slowrx (C), QSSTV (C++, GPL-3.0), Robot36 by xdsopl (Java). Check
  each licence for GPL-3.0 compatibility before porting code. Timing reference: JL Barber, "Proposal for
  SSTV Mode Specifications" (Dayton 2000).
- Implement in Dart if it keeps up in real time, else C via FFI like `packages/codec2_ffi`.

## Radio settings

- Wide (25 kHz) channel. ISS Doppler on 2 m is about +/-3.5 kHz, harmless in wide mode.
- Squelch fully open for satellite passes (the firmware mutes RX audio while squelched).
- SA818 filters on (normal pre/de-emphasis) is fine for SSTV; check both settings in Phase 0.
- TX: put a 1 s leader before the VIS code to cover the SA818 TX audio mute after PTT. Long modes key for
  about 2 minutes, so watch module temperature and use low power when testing.

## Tests

- RX: the HackRF transmits reference SSTV audio, FM-modulated (`sdr.fm_modulate` + `sdr.transmit`), into
  the KV4P at several levels; the app decodes it; compare with the source image.
- TX: KV4P -> HackRF capture -> `sdr.fm_demod` -> independent decoder (slowrx, QSSTV or a Python decoder).
- Real ISS reception during an announced ARISS SSTV event (see ariss.org) as the final check.

## Done when

Phase 0 numbers are in `tools/hwtest/README.md`; the app decodes Robot36 and PD120 from HackRF test
signals with clean images at good signal levels, with auto mode detection and slant correction; images
are saved and shareable; Robot36 TX from the app decodes in an independent decoder; ideally one real ISS
image.
