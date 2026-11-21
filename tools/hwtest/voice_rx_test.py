"""Radio->phone voice path: HackRF FM tone -> SA818 RX -> ADC -> Opus over BLE -> decode -> analysis."""
import argparse, time
import numpy as np
from txlib import open_radio
from kv4p import SAMPLE_RATE
import sdr, analyze

ap = argparse.ArgumentParser()
ap.add_argument("--freq", type=float, default=145.4125)
ap.add_argument("--transport", default="ble")
ap.add_argument("--dev", type=float, default=3000)
ap.add_argument("--secs", type=float, default=8)
ap.add_argument("--txvga", type=int, default=0)
ap.add_argument("--wav", default="")
args = ap.parse_args()
fs = SAMPLE_RATE

r = open_radio(args.transport)
r.group(args.freq, squelch=0)
time.sleep(1.0)
r.clear_rx()
t = np.arange(int(48000 * args.secs)) / 48000
iq = sdr.fm_modulate(np.sin(2 * np.pi * 1000 * t), 48000, deviation_hz=args.dev, peak=1.0)
t0 = time.time()
sdr.transmit(iq, args.freq * 1e6, txvga=args.txvga)
t1 = time.time()
time.sleep(0.5)
frames = list(r.rx_opus)
pcm = r.rx_pcm().astype(np.float64)
r.close()
ts = np.array([f[0] for f in frames])
# frame rate measured over the whole streaming period
rate = (len(ts) - 1) / (ts[-1] - ts[0])
gaps = np.diff(ts)
print(f"frames {len(ts)}, {rate:.3f} frames/s (expect 50.000), max gap {1000*gaps.max():.0f} ms, "
      f"gaps>60ms: {(gaps > 0.06).sum()}, avg opus {np.mean([len(f[1]) for f in frames]):.1f} B")
if args.wav:
    sdr.write_wav(args.wav, pcm / 32768, fs, normalize=False)
x = pcm / 32768
on, off = analyze.tone_region(x, fs, 1000)
mid = x[on + int(0.2 * fs): off - int(0.2 * fs)]
f, sinad = analyze.tone_stats(mid, fs, 1000)
ev, frac, _ = analyze.envelope_dropouts(mid, fs, 1000)
print(f"tone {f:.2f} Hz -> ADC true rate ~{16000*1000/f:.0f} Hz; SINAD {sinad:.1f} dB; "
      f"level {20*np.log10(np.sqrt(2)*np.std(mid)+1e-9):.1f} dBFS pk; dropouts {ev} ({100*frac:.1f}%); "
      f"tone duration {len(x[on:off])/fs:.2f}s vs tx {args.secs}s")
for _, m in r.logs:
    if "STATS" in m:
        print("  fw:", m.strip()[m.find("[STATS]"):])
