"""SA818 TX audio path at low frequencies, using the debug firmware's tone generator (COMMAND_HOST_DEBUG_TONE),
which writes straight into the PDM output (no Opus, no limiter).

  python tx_lowfreq.py [usb|ble] [sweep] [clip]

sweep: each test frequency together with a 1 kHz reference tone; prints the level relative to 1 kHz.
clip:  a large 25 Hz tone plus a small 1 kHz tone. If the SA818 clips *before* its high-pass, the 1 kHz tone is
       chopped at every 25 Hz peak (AM on the 1 kHz tone) although the 25 Hz tone on air is small; if it clips
       after, the 1 kHz tone stays clean until the 25 Hz output itself reaches the limit.
"""
import sys
import time

import numpy as np
from scipy import signal

import sdr
from txlib import open_radio

F = 145.4125
FS = 48000
TONE_S = 3.5


GAIN = (32, 20)  # HackRF Pro LNA/VGA: puts the radio at ~70 of 127 counts on this bench (8/10 gave 1-2 counts)


def carrier_span(iq, rate=sdr.SDR_RATE):
    """(on, off) in seconds: where the received carrier is present."""
    blk = rate // 100
    p = np.array([np.mean(np.abs(iq[i:i + blk]) ** 2) for i in range(0, len(iq) - blk, blk)])
    on = np.flatnonzero(p > 0.25 * np.percentile(p, 90))
    return on[0] / 100, (on[-1] + 1) / 100


def play(r, f1, a1, f2, a2, seconds=TONE_S):
    """Plays the tones; returns (demodulated audio in Hz, carrier on time, carrier off time)."""
    cap = sdr.Capture(F * 1e6, seconds + 2.5, lna=GAIN[0], vga=GAIN[1]).start()
    time.sleep(0.8)
    n0 = len(r.m17_done)
    r.debug_tone(f1, a1, f2, a2, seconds)
    t0 = time.time()
    while len(r.m17_done) == n0 and time.time() - t0 < seconds + 4:
        time.sleep(0.02)
    iq = cap.wait()
    on, off = carrier_span(iq)
    return sdr.fm_demod(iq, audio_rate=FS, chan_bw=16000).astype(float), on, off


def active_window(on, seconds=TONE_S):
    """Tone part after the SA818's TX audio mute and fade-in (~0.9 s after PTT); the tone starts at PTT."""
    return int((on + 1.1) * FS), int((on + seconds - 0.05) * FS)


def fit_tones(x, freqs):
    t = np.arange(len(x)) / FS
    cols = [np.ones_like(t)]
    for f in freqs:
        cols += [np.cos(2 * np.pi * f * t), np.sin(2 * np.pi * f * t)]
    c, *_ = np.linalg.lstsq(np.column_stack(cols), x, rcond=None)
    amps = [float(np.hypot(c[1 + 2 * i], c[2 + 2 * i])) for i in range(len(freqs))]
    resid = x - np.column_stack(cols) @ c
    return amps, float(c[0]), resid


def sweep(r):
    print("frequency response (level relative to the 1 kHz reference, 1000 Hz dev test tone + 500 Hz dev ref):")
    rows = []
    for f in [10, 15, 20, 25, 30, 40, 50, 70, 100, 150, 200, 300, 500, 2000, 3000]:
        a, on, off = play(r, f, 1000.0, 1000.0, 500.0)
        s, e = active_window(on)
        amps, dc, _ = fit_tones(a[s:e], [f, 1000.0])
        rel = 20 * np.log10(amps[0] / 1000.0) - 20 * np.log10(amps[1] / 500.0)
        rows.append((f, rel))
        print(f"  {f:5d} Hz: {rel:+6.1f} dB   (1 kHz ref on air {amps[1]:.0f} Hz dev, carrier offset {dc:+.0f} Hz)")
    return rows


def clip_test(r):
    print("clip location: 25 Hz tone at A (Hz dev, drive level) + 1 kHz tone at 400 Hz dev")
    for A in [500, 1500, 3000, 4500, 6000, 9000]:
        a, on, off = play(r, 25.0, A, 1000.0, 400.0)
        s, e = active_window(on)
        x = a[s:e]
        amps, dc, resid = fit_tones(x, [25.0, 50.0, 75.0, 125.0, 1000.0, 975.0, 1025.0, 950.0, 1050.0])
        lf, h2, h3, h5, k1, sb1l, sb1u, sb2l, sb2u = amps
        b, aa = signal.butter(2, [800, 1200], btype="band", fs=FS)
        env = np.abs(signal.hilbert(signal.filtfilt(b, aa, x)))[FS // 10: -FS // 10]
        depth = (np.percentile(env, 99) - np.percentile(env, 1)) / (np.percentile(env, 99) + np.percentile(env, 1))
        print(f"  A {A:5d}: 25 Hz on air {lf:6.0f} Hz (x{lf / A:.3f}), harmonics 50/75/125: {h2:4.0f}/{h3:4.0f}/{h5:4.0f}, "
              f"1 kHz {k1:4.0f}, sidebands +-25: {sb1l:3.0f}/{sb1u:3.0f} +-50: {sb2l:3.0f}/{sb2u:3.0f}, "
              f"1 kHz AM depth {depth * 100:4.1f}%, peak {np.max(np.abs(x - dc)):5.0f}")


def main():
    args = sys.argv[1:]
    transport = args[0] if args and args[0] in ("usb", "ble") else "usb"
    todo = [a for a in args if a in ("sweep", "clip")] or ["sweep", "clip"]
    r = open_radio(transport)
    r.group(F, bw=1)
    time.sleep(0.8)
    r.filters(False, False, False)
    time.sleep(0.5)
    if "clip" in todo:
        clip_test(r)
    if "sweep" in todo:
        sweep(r)
    r.close()


if __name__ == "__main__":
    main()
