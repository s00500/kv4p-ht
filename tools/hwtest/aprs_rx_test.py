"""APRS RX: HackRF sends AFSK packets -> SA818 RX -> ADC -> Opus over the link -> host decode -> direwolf."""
import sys, time, subprocess, numpy as np
from txlib import open_radio
from ax25 import ui_frame, afsk
import sdr

transport = sys.argv[1] if len(sys.argv) > 1 else "ble"
F = 145.4125
r = open_radio(transport); r.verbose = False
r.group(F, squelch=0); time.sleep(1.0)
if len(sys.argv) > 2 and sys.argv[2] == "emph":
    r.filters(pre=True); time.sleep(0.5)
results = {}
for label, preemph, dev in [("flat 3k", None, 3000), ("pre-emph 3k", 75, 3000), ("flat 1.5k (weak)", None, 1500)]:
    n_ok = 0
    r.clear_rx()
    sig = []
    for i in range(5):
        fr = ui_frame("OE1LBS-9", "APZKV4", ["WIDE1-1"], f"=4812.{i:02d}N/01622.00E>kv4p rx test {label} #{i}")
        sig += [np.zeros(int(0.4 * 48000)), afsk(fr)]
    audio = np.concatenate(sig + [np.zeros(int(0.4 * 48000))])
    iq = sdr.fm_modulate(audio, 48000, deviation_hz=dev, preemph_us=preemph, peak=1.0)
    sdr.transmit(iq, F * 1e6, txvga=20)
    time.sleep(0.4)
    pcm = r.rx_pcm()
    wav = f"../../.scratchpad/aprs_rx_{label.split()[0]}.wav"
    sdr.write_wav(wav, pcm / 32768, 16000, normalize=False)
    out = subprocess.run(["atest", wav], capture_output=True, text=True).stdout
    dec = sorted({l.split("#")[-1].strip() for l in out.splitlines() if "kv4p rx test" in l})
    print(f"{label:17s}: direwolf decoded {len(dec)}/5 from received audio ({len(pcm)/16000:.1f}s)", flush=True)
r.close()
