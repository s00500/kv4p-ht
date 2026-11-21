"""Residual noise in TX while sending digital silence: hum/buzz level relative to 2.9 kHz deviation."""
import sys, time, numpy as np
from txlib import *
fs = SAMPLE_RATE
pcm = np.zeros(int(fs * 3.0), np.int16)
r = open_radio(sys.argv[1] if len(sys.argv) > 1 else "ble")
r.group(145.4125); time.sleep(0.8)
audio, info = tx_capture(r, pcm, 145.4125, bitrate=24000)
r.close()
seg = audio[int(1.2 * fs): int(2.8 * fs)]
seg = seg - seg.mean()
X = np.abs(np.fft.rfft(seg * np.hanning(len(seg)))) ** 2; f = np.fft.rfftfreq(len(seg), 1 / fs)
rms = np.sqrt(np.mean(seg ** 2))
ref = 2900 / np.sqrt(2)
top = [f"{f[k]:.0f}" for k in np.argsort(X * (f > 10))[::-1][:6]]
print(f"{sys.argv[1] if len(sys.argv)>1 else 'ble'}: silence residual {20*np.log10(rms/ref):.1f} dB rel full deviation; strongest components (Hz): {', '.join(top)}")
