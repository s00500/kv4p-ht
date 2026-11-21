import sys, time, struct, numpy as np
from txlib import open_radio
import sdr, analyze
r = open_radio(sys.argv[1] if len(sys.argv) > 1 else "ble")
r.group(145.4125, squelch=0); time.sleep(1)
t = np.arange(int(48000 * 6)) / 48000
iq = sdr.fm_modulate(np.sin(2*np.pi*1000*t), 48000, 3000, peak=1.0)
for br, cx in [(24000, 3), (24000, 1), (24000, 0), (16000, 1), (32000, 0)]:
    r.send(0x72, struct.pack("<IB", br, cx)); time.sleep(0.5)
    r.clear_rx(); r.logs.clear()
    t0 = time.time(); sdr.transmit(iq, 145.4125e6, txvga=20); dt = time.time() - t0
    time.sleep(10.5 - dt)  # STATS line comes every 10 s
    fr = list(r.rx_opus); ts = np.array([f[0] for f in fr])
    x = r.rx_pcm() / 32768
    on, off = analyze.find_onset(np.abs(x), 16000, 0.3)
    _, sinad = analyze.tone_stats(x[on+8000: on+8000+48000], 16000, 1000)
    st = [m for _, m in r.logs if "STATS" in m]
    print(f"{br:5d} bps cx{cx}: {(len(ts)-1)/(ts[-1]-ts[0]):.2f} frames/s, SINAD {sinad:.1f} dB | {st[-1][st[-1].find('raw'):].strip() if st else ''}", flush=True)
r.close()
