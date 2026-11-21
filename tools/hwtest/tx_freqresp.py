import sys, time, numpy as np
from scipy import signal
from txlib import *
fs = SAMPLE_RATE
freqs = [300, 600, 1000, 1200, 1700, 2200, 2700, 3200]
seg = int(0.4 * fs)
t = np.arange(seg) / fs
amp = 10 ** (-28 / 20)  # well inside the linear region
pcm = np.concatenate([np.zeros(int(0.4*fs)), amp*np.sin(2*np.pi*1000*t)] + [amp*np.sin(2*np.pi*f*t) for f in freqs]) * 32767
r = open_radio("ble")
r.group(145.4125, bw=1)
time.sleep(0.5)
for flags in [(False, False, False), (True, True, True)]:
    r.filters(*flags)
    time.sleep(0.5)
    audio, info = tx_capture(r, pcm.astype(np.int16), 145.4125, bitrate=32000)
    # locate the 1 kHz marker segment by correlation
    ref = np.sin(2*np.pi*1000*t[: int(0.3*fs)])
    k = locate(audio, ref)
    res = []
    for i, f in enumerate(freqs):
        s = audio[k + (i+1)*seg + int(0.08*fs): k + (i+2)*seg - int(0.05*fs)]
        b, a = signal.butter(2, [f*0.85, f*1.15], btype="band", fs=fs)
        res.append(np.sqrt(2)*np.std(signal.filtfilt(b, a, s)))
    ref1k = res[freqs.index(1000)]
    print(f"filters pre/hi/lo={flags}: " + "  ".join(f"{f}:{20*np.log10(v/ref1k):+.1f}" for f, v in zip(freqs, res)) + f"  (1k dev {ref1k:.0f} Hz)")
r.filters(False, False, False)
time.sleep(0.3)
r.close()
