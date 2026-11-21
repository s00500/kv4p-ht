"""Audio analysis helpers for loopback tests."""
import numpy as np
from scipy import signal


def tone_stats(x, fs, f0):
    """Return (measured freq, SINAD dB) for a segment containing a single tone."""
    x = np.asarray(x, np.float64)
    x = x - np.mean(x)
    n = len(x)
    w = np.hanning(n)
    X = np.abs(np.fft.rfft(x * w, 8 * n))
    f = np.fft.rfftfreq(8 * n, 1 / fs)
    band = (f > f0 * 0.8) & (f < f0 * 1.2)
    k = np.argmax(X * band)
    # parabolic interpolation
    if 0 < k < len(X) - 1:
        a, b, c = np.log(X[k - 1] + 1e-12), np.log(X[k] + 1e-12), np.log(X[k + 1] + 1e-12)
        k = k + 0.5 * (a - c) / (a - 2 * b + c)
    fm = k * fs / (8 * n)
    # SINAD: notch out the tone +-50 Hz, compare power (300..3400 Hz voice band)
    P = np.abs(np.fft.rfft(x * w)) ** 2
    ff = np.fft.rfftfreq(n, 1 / fs)
    vb = (ff > 300) & (ff < 3400)
    tone = vb & (np.abs(ff - fm) < 50)
    sinad = 10 * np.log10(P[tone].sum() / (P[vb & ~tone].sum() + 1e-12))
    return fm, sinad


def envelope_dropouts(x, fs, f0, win_ms=5, thresh=0.3):
    """Detect dropouts in a steady tone: windows where the envelope falls below thresh*median."""
    b, a = signal.butter(4, [f0 * 0.7, f0 * 1.3], btype="band", fs=fs)
    y = signal.filtfilt(b, a, x)
    env = np.abs(signal.hilbert(y))
    nb = int(fs * win_ms / 1000)
    m = len(env) // nb
    e = env[: m * nb].reshape(m, nb).mean(axis=1)
    med = np.median(e)
    low = e < thresh * med
    # count separate dropout events
    events = int(np.sum(low[1:] & ~low[:-1]) + (1 if low[0] else 0))
    return events, float(low.mean()), e / (med + 1e-12)


def find_onset(x, fs, thresh_ratio=0.2, win_ms=10):
    nb = int(fs * win_ms / 1000)
    m = len(x) // nb
    e = np.sqrt(np.mean(np.asarray(x[: m * nb]).reshape(m, nb) ** 2, axis=1))
    th = thresh_ratio * np.percentile(e, 95)
    idx = np.nonzero(e > th)[0]
    if len(idx) == 0:
        return None, None
    return idx[0] * nb, (idx[-1] + 1) * nb


def tone_region(x, fs, f0, win_ms=5, min_ms=100):
    """Longest run where the f0 band envelope is above half its 95th percentile -> (start, end) samples.
    Short bursts (key-up clicks) and broadband noise (open squelch) are ignored."""
    b, a = signal.butter(4, [f0 * 0.8, f0 * 1.2], btype="band", fs=fs)
    env = np.abs(signal.hilbert(signal.filtfilt(b, a, x)))
    nb = int(fs * win_ms / 1000)
    e = env[: len(env) // nb * nb].reshape(-1, nb).mean(axis=1)
    on = e > 0.5 * np.percentile(e, 95)
    best, i = (0, 0), 0
    while i < len(on):
        if on[i]:
            j = i
            # tolerate dips up to 60 ms inside the run (those are what we want to count)
            while j < len(on) and (on[j] or on[j:j + 12].any()):
                j += 1
            if j - i > best[1] - best[0]:
                best = (i, j)
            i = j
        else:
            i += 1
    if (best[1] - best[0]) * win_ms < min_ms:
        return None, None
    return best[0] * nb, best[1] * nb
