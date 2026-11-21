"""HackRF helpers: capture + FM demod, and FM modulate + transmit."""
import os
import subprocess
import tempfile
import threading

import numpy as np
from scipy import signal

SDR_RATE = 2_000_000
OFFSET = 250_000  # tune the HackRF this far below the target to dodge the DC spike


def _tmp(name):
    d = os.path.join(os.path.dirname(__file__), "..", "..", ".scratchpad", "sdr")
    os.makedirs(d, exist_ok=True)
    return os.path.abspath(os.path.join(d, name))


class Capture:
    """Background hackrf_transfer -r capture."""

    def __init__(self, freq_hz, seconds, rate=SDR_RATE, lna=16, vga=16, amp=False, offset=OFFSET):
        self.freq = freq_hz
        self.rate = rate
        self.offset = offset
        self.path = _tmp("cap.iq")
        n = int(seconds * rate)
        self.cmd = ["hackrf_transfer", "-r", self.path, "-f", str(int(freq_hz - offset)),
                    "-s", str(rate), "-n", str(n), "-l", str(lna), "-g", str(vga),
                    "-a", "1" if amp else "0"]
        self.proc = None

    def start(self):
        self.proc = subprocess.Popen(self.cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        return self

    def wait(self):
        _, err = self.proc.communicate()
        if self.proc.returncode != 0:
            raise RuntimeError(err.decode())
        raw = np.fromfile(self.path, dtype=np.int8).astype(np.float32) / 128.0
        iq = raw[0::2] + 1j * raw[1::2]
        # shift target to baseband
        n = np.arange(len(iq))
        iq = iq * np.exp(-2j * np.pi * self.offset * n / self.rate)
        return iq.astype(np.complex64)


def channel_power_db(iq, rate=SDR_RATE, bw=25_000, block=0.01):
    """Per-block power (dB) in +-bw/2 around baseband."""
    taps = signal.firwin(255, bw / 2, fs=rate)
    x = signal.lfilter(taps, 1, iq)
    nb = int(block * rate)
    nblk = len(x) // nb
    p = np.mean(np.abs(x[: nblk * nb].reshape(nblk, nb)) ** 2, axis=1)
    return 10 * np.log10(p + 1e-12)


def fm_demod(iq, rate=SDR_RATE, audio_rate=16000, chan_bw=16_000, deemph_us=None):
    """Narrowband FM demodulator -> float audio in units of Hz deviation."""
    # decimate to 200 kHz in two steps
    d1 = rate // 200_000
    x = signal.decimate(iq, d1, ftype="fir", zero_phase=False) if d1 > 1 else iq
    fs = rate // d1
    taps = signal.firwin(301, chan_bw / 2 + 2000, fs=fs)
    x = signal.lfilter(taps, 1, x)
    ph = np.angle(x[1:] * np.conj(x[:-1]))
    dev = ph * fs / (2 * np.pi)  # instantaneous frequency in Hz
    up, down = audio_rate, fs
    g = np.gcd(up, down)
    a = signal.resample_poly(dev, up // g, down // g)
    if deemph_us:
        tau = deemph_us * 1e-6
        alpha = 1 - np.exp(-1 / (audio_rate * tau))
        a = signal.lfilter([alpha], [1, alpha - 1], a)
    return a.astype(np.float32)


def fm_modulate(audio, audio_rate, deviation_hz=3000, rate=SDR_RATE, preemph_us=None, peak=None):
    """audio (float, nominal +-1) -> complex baseband FM at `rate`."""
    a = np.asarray(audio, dtype=np.float64)
    if peak is None:
        peak = np.max(np.abs(a)) or 1.0
    a = a / peak
    if preemph_us:
        tau = preemph_us * 1e-6
        # simple first-order high-shelf (pre-emphasis) normalised at 1 kHz
        b, aa = signal.bilinear([tau, 1], [tau / 10, 1], fs=audio_rate)
        a = signal.lfilter(b, aa, a)
        a /= np.max(np.abs(a)) or 1
    g = np.gcd(rate, audio_rate)
    up = signal.resample_poly(a, rate // g, audio_rate // g)
    phase = 2 * np.pi * deviation_hz * np.cumsum(up) / rate
    return np.exp(1j * phase).astype(np.complex64)


def transmit(iq, freq_hz, rate=SDR_RATE, txvga=0, amp=False, offset=OFFSET, lead_s=0.2):
    """Transmit complex baseband (blocking). Signal is offset so the DC/LO leak stays off-channel."""
    n = np.arange(len(iq))
    sig = iq * np.exp(2j * np.pi * offset * n / rate)
    pad = np.zeros(int(lead_s * rate), np.complex64)
    sig = np.concatenate([pad, sig, pad])
    raw = np.empty(2 * len(sig), np.int8)
    raw[0::2] = np.clip(np.real(sig) * 100, -127, 127).astype(np.int8)
    raw[1::2] = np.clip(np.imag(sig) * 100, -127, 127).astype(np.int8)
    path = _tmp("tx.iq")
    raw.tofile(path)
    cmd = ["hackrf_transfer", "-t", path, "-f", str(int(freq_hz - offset)), "-s", str(rate),
           "-x", str(txvga), "-a", "1" if amp else "0"]
    p = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise RuntimeError(p.stderr.decode())


def transmit_async(*a, **kw):
    th = threading.Thread(target=transmit, args=a, kwargs=kw, daemon=True)
    th.start()
    return th


def write_wav(path, audio, rate, normalize=True):
    import soundfile as sf

    a = np.asarray(audio, dtype=np.float64)
    if normalize:
        a = a / (np.max(np.abs(a)) or 1) * 0.9
    sf.write(path, a, rate, subtype="PCM_16")
