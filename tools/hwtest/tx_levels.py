"""TX level sweep: 1 kHz tone steps separated by silence; reports deviation and harmonics per step."""
import sys, time, numpy as np
from scipy import signal
from txlib import *
fs = SAMPLE_RATE
TONE = float(sys.argv[5]) if len(sys.argv) > 5 else 1000.0
levels_db = [int(x) for x in sys.argv[3].split(",")] if len(sys.argv) > 3 else [-33, -27, -24, -21, -18, -15, -12, -6, -1]
seg, gap = int(0.5 * fs), int(0.25 * fs)
t = np.arange(seg) / fs
parts = [np.zeros(int(0.4 * fs))]
for d in levels_db:
    parts += [10 ** (d / 20) * np.sin(2 * np.pi * TONE * t), np.zeros(gap)]
pcm = np.concatenate(parts) * 32767
transport = sys.argv[1] if len(sys.argv) > 1 else "ble"
bw = int(sys.argv[2]) if len(sys.argv) > 2 else 1
r = open_radio(transport)
r.group(145.4125, bw=bw)
time.sleep(0.8)
if 'emph' in sys.argv:
    r.filters(pre=True); time.sleep(0.5)
if len(sys.argv) > 5:
    globals()['TONE'] = float(sys.argv[5])
audio, info = tx_capture(r, pcm.astype(np.int16), 145.4125, bitrate=32000)
r.close()
sdr.write_wav("../../.scratchpad/tx_levels.wav", audio, fs)
b, a = signal.butter(4, [TONE*0.7, TONE*1.3], btype="band", fs=fs)
env = np.abs(signal.hilbert(signal.filtfilt(b, a, audio)))
nb = int(0.01 * fs)
e = env[: len(env) // nb * nb].reshape(-1, nb).mean(axis=1)
on = e > max(25, 0.2 * np.percentile(e, 20) + 4 * np.median(e[:20]))
# segments = runs of 'on' longer than 0.3 s
runs, i = [], 0
while i < len(on):
    if on[i]:
        j = i
        while j < len(on) and on[j]: j += 1
        if j - i > 30: runs.append((i * nb, j * nb))
        i = j
    else:
        i += 1
print(f"bw={'wide' if bw else 'narrow'}: found {len(runs)} tone segments for {len(levels_db)} levels")
for d, (s0, s1) in zip(levels_db[-len(runs):] if len(runs) < len(levels_db) else levels_db, runs[-len(levels_db):]):
    s = audio[s0 + int(0.1 * fs): s1 - int(0.05 * fs)]
    f, sinad = analyze.tone_stats(s, fs, TONE)
    X = np.abs(np.fft.rfft(s * np.hanning(len(s)))); ff = np.fft.rfftfreq(len(s), 1 / fs)
    h = [X[np.argmin(np.abs(ff - k * TONE))] for k in (1, 2, 3)]
    print(f"in {d:4d} dBFS -> dev {np.sqrt(2)*np.std(s):5.0f} Hz pk  SINAD {sinad:5.1f} dB  H2 {20*np.log10(h[1]/h[0]):6.1f}  H3 {20*np.log10(h[2]/h[0]):6.1f} dBc")
