"""Sweep I2S-ADC rate request / APLL and measure true rate, timing jitter and SINAD on raw samples."""
import sys, time, struct, numpy as np
from scipy import signal
from txlib import open_radio
import sdr, analyze

configs = [(16125,1),(32250,1),(64500,1),(16125,1),(32250,1),(64500,1),(128990,1),(48375,1)]
N = 16000
r = open_radio(sys.argv[1] if len(sys.argv) > 1 else "usb")
r.verbose = False
raw = {}
orig = r._on_cmd
def hook(cmd, p):
    if cmd == 0x70:
        raw[struct.unpack("<I", p[:4])[0]] = np.frombuffer(p[4:], dtype=np.int16)
    else:
        orig(cmd, p)
r.parser.cb = hook
r.group(145.4125, squelch=0)
time.sleep(1.0)
t = np.arange(int(48000 * 4.5)) / 48000
tone_iq = sdr.fm_modulate(np.sin(2*np.pi*1000*t), 48000, 3000, peak=1.0)
for rate, apll in configs:
    raw.clear()
    r.send(0x71, struct.pack("<IB", rate, apll))
    th = sdr.transmit_async(tone_iq, 145.4125e6, txvga=20)
    time.sleep(1.5)
    r.send(0x70, struct.pack("<H", N))
    t0 = time.time()
    while sum(len(v) for v in raw.values()) < N and time.time() - t0 < 7:
        time.sleep(0.05)
    x = np.concatenate([raw[k] for k in sorted(raw)]).astype(np.int64) if raw else np.zeros(0)
    if len(x) < N:
        print(f"rate {rate} apll {apll}: capture failed ({len(x)})"); th.join(); continue
    v = (x & 0xFFF).astype(float); v -= v.mean()
    # nominal fs for analysis = request; derive real rate from tone pitch
    f, sinad = analyze.tone_stats(v, rate, 1000)
    true_rate = rate * 1000 / f
    b, a = signal.butter(4, [700, 1300], 'band', fs=rate)
    h = signal.hilbert(signal.filtfilt(b, a, v))[300:-300]
    ph = np.unwrap(np.angle(h)); n = np.arange(len(ph)); ph -= np.polyval(np.polyfit(n, ph, 1), n)
    jit = np.sqrt(2) * ph.std() / (2*np.pi*1000) * 1e6
    print(f"rate {rate:6d} apll {apll}: true {true_rate:8.1f} Hz, timing jitter {jit:5.1f} us pk, SINAD {sinad:5.1f} dB", flush=True)
    th.join()
r.send(0x71, struct.pack("<IB", 16125, 1))
r.close()
