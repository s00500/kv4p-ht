"""Radio APRS TX (args: [ble|usb] [count] [emph]): AX.25 frame -> ESP32 AFSK -> SA818 -> HackRF -> FM demod -> direwolf (atest)."""
import sys, time, subprocess, numpy as np
from txlib import open_radio
from ax25 import ui_frame
import sdr

transport = sys.argv[1] if len(sys.argv) > 1 else "ble"
n = int(sys.argv[2]) if len(sys.argv) > 2 else 3
F = 145.4125
r = open_radio(transport)
r.verbose = False
r.group(F)
time.sleep(0.8)
if 'emph' in sys.argv:
    r.filters(pre=True); time.sleep(0.5)
ok = 0
for i in range(n):
    info = f":OE1LBS-1 :kv4p hw test {i}{{{i+1:02d}" if i % 2 else f"=4812.00N/01622.00E-kv4p-ht test {i}"
    frame = ui_frame("OE1LBS-7", "APZKV4", ["WIDE1-1"], info)
    cap = sdr.Capture(F * 1e6, 3.0, lna=8, vga=10).start()
    time.sleep(0.7)
    done0 = r.aprs_done
    t0 = time.time()
    r.aprs(frame)
    while r.aprs_done == done0 and time.time() - t0 < 5:
        time.sleep(0.01)
    tx_ms = (time.time() - t0) * 1000
    iq = cap.wait()
    audio = sdr.fm_demod(iq, audio_rate=48000, chan_bw=16000)
    wav = f"../../.scratchpad/aprs_tx_{i}.wav"
    sdr.write_wav(wav, audio, 48000)
    out = subprocess.run(["atest", wav], capture_output=True, text=True).stdout
    dec = [l for l in out.splitlines() if "OE1LBS" in l and ">" in l]
    ok += bool(dec)
    print(f"#{i}: {len(frame)} B frame, TX_DONE after {tx_ms:.0f} ms -> {'DECODED: ' + dec[0].strip() if dec else 'not decoded'}", flush=True)
print(f"{ok}/{n} decoded by direwolf")
r.close()
