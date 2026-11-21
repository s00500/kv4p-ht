"""Are the first and last moments of a transmission preserved? Sends a chirp marker at start and end."""
import sys, time, numpy as np
from scipy import signal
from txlib import *
from kv4p import encode_opus_frames
fs = SAMPLE_RATE
d = 2.0
t = np.arange(int(fs * d)) / fs
x = 0.05 * np.sin(2 * np.pi * 800 * t)
x[: int(0.15 * fs)] = 0.05 * np.sin(2 * np.pi * 1700 * t[: int(0.15 * fs)])    # 150 ms marker at start
x[-int(0.15 * fs):] = 0.05 * np.sin(2 * np.pi * 2500 * t[-int(0.15 * fs):])    # 150 ms marker at end
pcm = (x * 32767).astype(np.int16)
r = open_radio(sys.argv[1] if len(sys.argv) > 1 else "ble")
r.group(145.4125); time.sleep(0.8)
# host starts streaming right at PTT, releases PTT right after the last packet (like a user)
audio, info = tx_capture(r, pcm, 145.4125, pre_ptt_s=0.0, tail_s=0.0, bitrate=24000)
r.close()
def present(f0):
    b, a = signal.butter(4, [f0 * 0.9, f0 * 1.1], 'band', fs=fs)
    e = np.abs(signal.hilbert(signal.filtfilt(b, a, audio)))
    nb = int(0.005 * fs); e = e[: len(e) // nb * nb].reshape(-1, nb).mean(1)
    ref = np.percentile(np.abs(signal.hilbert(signal.filtfilt(*signal.butter(4, [700, 900], 'band', fs=fs), audio))), 90)
    on = np.nonzero(e > 0.5 * ref)[0]
    return len(on) * 5, (on[0] * 5 if len(on) else None)
s_ms, s_at = present(1700); e_ms, e_at = present(2500)
m_ms, m_at = present(800)
print(f"main tone audible from +{m_at} ms; start marker: {s_ms} ms of 150 audible (at +{s_at} ms after carrier); end marker: {e_ms} ms of 150 audible; carrier {info['keyed_s']:.2f} s for {d:.2f} s of audio")
