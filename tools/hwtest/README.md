# KV4P-HT hardware test harness

Host-side tools that exercise the real radio over USB serial or BLE, with a HackRF as the "other
station". Everything here measures the actual RF signal, not just the firmware's view of it.

**Transmits:** the tests key the radio (low power) and the HackRF (TX VGA 20, no amp) for a few seconds at
a time on **145.4125 MHz** (2 m FM simplex, not the APRS frequency, so nothing is gated to APRS-IS).
APRS test frames use the source call `OE1LBS-7`/`-9`. Change `F`/`--freq` and the calls if needed.

## Setup

```bash
uv venv -p 3.13 .scratchpad/venv
VIRTUAL_ENV=.scratchpad/venv uv pip install numpy scipy bleak opuslib pyserial soundfile matplotlib pesq pystoi
brew install hackrf opus direwolf   # direwolf provides `atest`
```

`opuslib`'s encoder ctl calls are variadic and fail on Apple Silicon; `kv4p.py` builds `opus_shim.c`
on first use to set bitrate/complexity. On macOS, the terminal needs Bluetooth permission for BLE.

## Run everything

```bash
tools/hwtest/run_all.sh          # both transports, ~10 minutes
tools/hwtest/run_all.sh ble
```

Results on firmware 18 (both transports):

| Test | Result |
|---|---|
| Voice RX: HackRF 1 kHz / 3 kHz dev -> radio -> Opus -> host | 50.0 frames/s, true rate 16000 Hz, SINAD ~27 dB, no dropouts |
| Voice TX level sweep -30..-1 dBFS | linear to -24 dBFS, limited at ~2.95 kHz dev, harmonics < -54 dBc |
| Voice TX first/last 150 ms after PTT down/up | 130-150 ms / 140-145 ms audible |
| Voice TX with 0/30/80 ms delivery jitter, 40 ms frames | 0 dropouts |
| APRS TX, decoded from the air by direwolf | 3/3 (also 4/4 with SA818 pre-emphasis on) |
| APRS RX through radio + Opus, decoded by direwolf | 14-15/15 (flat, pre-emphasized, weak) |

## Scripts

| Script | What it does |
|---|---|
| `kv4p.py` | Protocol client (`SerialRadio`, `BleRadio`), Opus helpers |
| `sdr.py` | HackRF capture + FM demod, FM modulate + transmit |
| `ax25.py` | AX.25 UI frame builder with FCS, Bell 202 AFSK generator |
| `smoke.py` | BLE connect + CONFIG/VERSION |
| `bandcheck.py` | Keys up and finds the carrier (confirms the module band) |
| `voice_rx_test.py` | RX frame rate, ADC sample rate, SINAD, dropouts |
| `tx_levels.py` | TX level sweep (`[ble|usb] [bw 0/1] [levels] [emph] [tone Hz]`) |
| `tx_edges.py` | Is audio at the very start/end of a transmission preserved? |
| `tx_jitter.py` | TX under delivery jitter and 40 ms frames |
| `tx_freqresp.py` | TX frequency response with SA818 filters off/on |
| `tx_noise.py` | Residual hum/noise on air while sending silence |
| `aprs_tx_test.py` | Radio APRS TX decoded by direwolf |
| `aprs_rx_test.py` | APRS from the HackRF through the radio's RX chain, decoded by direwolf |
| `m17_tx_test.py` | M17 voice TX (`[ble|usb] [--seconds S] [--dev HZ,HZ]`): known payloads -> radio -> HackRF -> `m17.py` receiver; checks LSF CRC/callsigns, every payload, LICH, EOS/EoT, deviation, pre-FEC BER. `--selftest` checks the decoder alone |
| `m17.py` | M17 stream receiver written from the spec (RRC matched filter, sync, Viterbi, Golay, CRC), independent of the firmware's libm17 |
| `m17_interop_test.py` | Real speech: TTS -> `c2enc` 3200 -> radio -> HackRF -> `m17.py` and the reference `m17-demod` (m17-cxx-demod); checks its payloads bit-exact and writes WAVs to `.scratchpad/m17_interop/`. Needs codec2 and m17-cxx-demod built (see the script's docstring) |
| `tx_lowfreq.py` | Debug-build tone generator (`0x74`, no Opus): SA818 TX response 10 Hz-3 kHz, and whether it clips before or after its high-pass (`[usb|ble] [sweep] [clip]`) |
| `m17_eq_design.py` | Designs the firmware's M17 pre-equaliser from the measured response, prints the C coefficients and the simulated ISI |
| `audio_quality.py` | Real speech both ways (TTS or `--file`), scored vs the original: PESQ nb/wb, STOI, pause noise, response; WAVs to `.scratchpad/audio_quality/` |
| `adc_sweep.py`, `opus_sweep.py` | Debug-build only: ADC rate/APLL and Opus bitrate/complexity sweeps |

Debug firmware builds (not `esp32dev-release`) accept extra commands used by these tools: `0x70`
capture raw ADC samples, `0x71` set ADC rate/APLL, `0x72` set RX Opus bitrate/complexity, `0x73` M17
deviation/equaliser, `0x74` test tones.

The M17 tools capture with HackRF gains LNA 32 / VGA 20 (`tx_lowfreq.GAIN`): with the bench layout of
2026-11-27 the older default of 8/10 left the radio at 1-2 of 127 counts, and the FM noise from that
quantisation dominated the measurement.

## M17 TX on firmware 19

| Test | Result |
|---|---|
| SA818 TX response, tones (filters off) | 4th-order high-pass: -1.9 dB at 100 Hz, -6.5 dB at 50 Hz, -22 dB at 20 Hz, -42 dB at 10 Hz |
| Clip location: 25 Hz at up to 9 kHz-equivalent drive + 1 kHz | linear, no sidebands: the SA818 limits only after its high-pass |
| M17 without equaliser | eye closed: raw BER 11%, LSF CRC bad, 3-8 of 100 frames |
| M17 with equaliser, outer 1.8 / 2.2 / 2.4 kHz, USB | 100/100 payloads exact, LICH, EOS, EoT ok; eye SNR 20-21 dB, raw BER <= 3e-4 |
| M17 with equaliser, defaults (2.4 kHz), BLE, 10 s | 250/250 payloads exact, 0 underruns, raw BER 2e-5 |
| Interop, real speech over BLE (`m17_interop_test.py`) | m17-demod: LSF ok, every frame from lock (frame 8-10) to EOS bit-exact, audio envelope correlation 0.999 with `c2dec` of the sent bits. m17-demod skips the first 10-16 frames while locking, also on its own `m17-mod` signal |
| RF spectrum at 2.4 kHz | 99% bandwidth 8.5 kHz, adjacent 12.5 kHz channel -36 dBc (ideal M17: 8.9 kHz, -34.6 dBc) |

## Hardware findings behind the firmware 18 changes

* Module is a 2 m SA818 (carrier on 145.4125 MHz within 60 Hz).
* SA818 mic input clips between -24 and -21 dBFS of PDM full scale (same in wide and narrow) -> TX limiter.
* SA818 passes no TX audio for 0.55-0.9 s after PTT, then fades it in; it also delays audio, so unkeying
  right after playout truncates the end -> TX hold-back, release play-out, 120 ms tail, 1.25 s APRS preamble.
* SA818 `SETFILTER` 1 = filter on: pre-emphasis +5.6 dB at 2.2 kHz, high-pass -11.5 dB at 300 Hz.
* ESP32 I2S-ADC: sample pairs swapped (mirror image at fs/2-f); at 16 kHz the fractional clock divider
  drops a sample every ~260 (61 Hz sidebands, 12 dB SINAD). Sampling at 128 kHz and decimating fixes it.
* Opus encoding took ~2/3 of a core; with BLE busy the ADC DMA overflowed (8% of RX audio lost) -> encoder
  moved to core 0. libopus' 60 KB scratch area (11 KB used) is capped at 24 KB.
* AFSK through Opus needs >= 20-24 kbps (tone error rate 3% at 16 kbps).
