"""Design the firmware's M17 TX pre-equaliser (m17_tx.h, M17_EQ_*) for the SA818's low-frequency high-pass.

The SA818 TX audio path (board coupling + module, SETFILTER all off) is a 4th-order high-pass, measured with
tx_lowfreq.py sweep (2026-11-27, within 0.13 dB from 10 Hz up; its minimum phase also matches the phase measured
from an M17 capture):

    H(s) = s^4 / ((s^2 + w0/Q0 s + w0^2) (s^2 + w1/Q1 s + w1^2)),  f0 = 32.14 Hz Q0 0.59, f1 = 31.4 Hz Q1 0.40

4FSK has energy down to DC, and the phase error of H reaches several hundred Hz: on air the eye was closed (raw BER
11%). A causal inverse would need unbounded gain at DC, and a causal partial inverse still leaves phase errors.
The pre-equaliser is instead the regularised zero-phase inverse

    E = conj(H) / (|H|^2 + lambda)   ->   overall E H = |H|^2 / (|H|^2 + lambda), real (no phase error)

With H = s^4/D(s): E = s^4 D(s) / (s^8 + lambda D(s) D(-s)). The denominator is even in s; with G(s) its
left-half-plane factor (s^8 + lambda D D(-) = (1 + lambda) G(s) G(-s)):

    E = [D(s) / G(s)]  x  [s^4 / G(-s)]
        causal IIR        anti-causal: the high-pass s^4/G(s) run backwards in time

The firmware runs the anti-causal part backwards over the current 40 ms frame plus M17_EQ_LOOKAHEAD frames of
look-ahead (zero initial state; the warm-up error is far below the noise), then the causal part forwards. Both are
two biquads at 16 kHz, bilinear transform, normalised to unity gain at 4 kHz.

  python m17_eq_design.py [lambda]    prints the C coefficient tables and the simulated ISI
"""
import sys

import numpy as np
from scipy import signal

import m17

FS16 = 16000
F0, Q0, F1, Q1 = 32.14, 0.59, 31.4, 0.40
LAMBDA = 0.01
LOOKAHEAD = 2
FRAME = 640


def d_poly(scale=1.0):
    w0, w1 = 2 * np.pi * F0 * scale, 2 * np.pi * F1 * scale
    return np.polymul([1, w0 / Q0, w0 ** 2], [1, w1 / Q1, w1 ** 2])


def design(lam=LAMBDA):
    """(sos_causal, sos_reverse) at 16 kHz."""
    D = d_poly()
    Dm = D * np.array([(-1) ** (len(D) - 1 - i) for i in range(len(D))])  # D(-s)
    s8 = np.zeros(9)
    s8[0] = 1
    r = np.roots(np.polyadd(s8, lam * np.polymul(D, Dm)))
    g = r[r.real < 0]
    sos_c = signal.zpk2sos(*signal.bilinear_zpk(np.roots(D), g, 1.0, FS16))
    sos_r = signal.zpk2sos(*signal.bilinear_zpk([0, 0, 0, 0], g, 1.0, FS16))
    for sos in (sos_c, sos_r):
        _, h = signal.sosfreqz(sos, [4000.0], fs=FS16)
        sos[0, :3] /= np.abs(h[0])
    return sos_c, sos_r


def equalise(x, sos_c, sos_r, lookahead=LOOKAHEAD):
    """What the firmware does, frame by frame (output aligned with the input, i.e. the delay removed)."""
    nfr = len(x) // FRAME
    x = np.concatenate([x[: nfr * FRAME], np.zeros(lookahead * FRAME)])
    zc = np.zeros((len(sos_c), 2))
    out = []
    for j in range(nfr):
        seg = x[j * FRAME: (j + lookahead + 1) * FRAME][::-1]
        yr = signal.sosfilt(sos_r, seg)[::-1][:FRAME]
        y, zc = signal.sosfilt(sos_c, yr, zi=zc)
        out.append(y)
    return np.concatenate(out)


def channel(x, scale=1.0):
    b, a = signal.bilinear([1, 0, 0, 0, 0], d_poly(scale), FS16)
    return signal.lfilter(b, a, x)


def isi(y16, syms):
    """ISI at the symbol centres after the RRC matched filter, in units of the +-1/+-3 levels."""
    idx = np.arange(len(syms)) * m17.SPS
    data = slice(96 * 64 + 200, len(syms) - 200)
    v = np.convolve(signal.resample_poly(y16, 3, 1), m17.rrc_taps() / m17.SPS, mode="same")[idx][data]
    e = v - np.asarray(syms, float)[data]
    return np.std(e), np.mean(np.abs(e) > 1) * 100


def main():
    lam = float(sys.argv[1]) if len(sys.argv) > 1 else LAMBDA
    sos_c, sos_r = design(lam)
    rng = np.random.default_rng(5)
    lsf = m17.make_lsf("OE1LBS", "@ALL")
    syms = [3, -3] * 96 * 32 + m17.encode_frame_symbols("LSF", lsf)
    for i in range(150):
        syms += m17.encode_frame_symbols("STR", lsf, i % 6, i, rng.bytes(16))
    x = m17.modulate(syms, 3.0)[::3]  # the firmware's 16 kHz output, outer level 3
    d = equalise(x, sos_c, sos_r)
    pre = 96 * 64 * 10 // 3
    print(f"lambda {lam}: no eq ISI rms {isi(channel(x), syms)[0]:.3f} ({isi(channel(x), syms)[1]:.2f}% symbol errors)")
    for sc in (1.0, 0.75, 1.25):
        e, ser = isi(channel(d, sc), syms)
        print(f"  with eq, channel corners x{sc}: ISI rms {e:.3f}, symbol errors {ser:.3f}%")
    print(f"  drive peak {np.max(np.abs(d[pre:])) / 3:.2f} x outer, on-air p99.9 {np.percentile(np.abs(channel(d)[pre:]), 99.9) / 3:.2f} x outer")
    for name, sos in (("M17_EQ_CAUSAL", sos_c), ("M17_EQ_REVERSE", sos_r)):
        print(f"static const M17Biquad {name}[2] = {{")
        for b0, b1, b2, a0, a1, a2 in sos:
            print("    {" + ", ".join(f"{v:.9e}f" for v in (b0, b1, b2, a1, a2)) + "},")
        print("};")


if __name__ == "__main__":
    main()
