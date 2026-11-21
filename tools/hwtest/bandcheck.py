import sys, time
import numpy as np
from kv4p import BleRadio
import sdr

F = float(sys.argv[1]) if len(sys.argv) > 1 else 145.4125
r = BleRadio()
r.connect()
r.config(high=False)
t0 = time.time()
while r.version is None and time.time() - t0 < 25:
    time.sleep(0.1)
print("version", r.version)
r.group(F, squelch=0)
time.sleep(1.0)
cap = sdr.Capture(F * 1e6, 4.0, lna=8, vga=10).start()
time.sleep(1.2)
r.ptt(True)
time.sleep(1.5)
r.ptt(False)
iq = cap.wait()
p = sdr.channel_power_db(iq, block=0.1)
print("channel power per 100ms (dB):", np.round(p, 1).tolist())
# where is the energy? FFT of the keyed part
seg = iq[int(1.6 * sdr.SDR_RATE): int(2.4 * sdr.SDR_RATE)]
spec = np.fft.fftshift(np.abs(np.fft.fft(seg[: 1 << 20])) ** 2)
freqs = np.fft.fftshift(np.fft.fftfreq(1 << 20, 1 / sdr.SDR_RATE))
k = np.argmax(spec)
print(f"strongest component at {freqs[k]:+.0f} Hz from {F} MHz")
r.close()
