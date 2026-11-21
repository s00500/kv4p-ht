"""TX robustness: steady tone under delivery jitter / bursts / 40 ms frames; dropouts in the played audio."""
import sys, time, numpy as np
from scipy import signal
from txlib import *
fs = SAMPLE_RATE
t = np.arange(int(fs * 4.0)) / fs
pcm = (10 ** (-26 / 20) * np.sin(2 * np.pi * 1000 * t) * 32767).astype(np.int16)
r = open_radio(sys.argv[1] if len(sys.argv) > 1 else "ble")
r.group(145.4125); time.sleep(0.8)
for label, fm, jit in [("20ms steady", 20, 0), ("20ms jitter 30ms", 20, 30), ("20ms jitter 80ms", 20, 80), ("40ms frames (Android)", 40, 0)]:
    audio, info = tx_capture(r, pcm, 145.4125, frame_ms=fm, jitter_ms=jit, bitrate=24000, pre_ptt_s=0.0, tail_s=0.0)
    on, off = analyze.tone_region(audio, fs, 1000)
    ev, frac, _ = analyze.envelope_dropouts(audio[on + int(0.05 * fs): off - int(0.05 * fs)], fs, 1000, thresh=0.5)
    print(f"{label:22s}: tone {(off - on) / fs:.2f}s of 4.00s, dropouts {ev} ({100*frac:.1f}% time)", flush=True)
r.close()
