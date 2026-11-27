"""Listen for an M17 transmission with the HackRF (receive only), then decode it with m17.py and, if
available, the reference m17-demod. For device tests where another client (the iOS app) transmits.

  python m17_listen.py [--freq MHz] [--timeout S] [--m17-demod PATH] [--c2dec PATH]

Triggers on the carrier (power in the 16 kHz channel vs. the band next to it), records until the carrier has
been gone for 0.5 s, then reports the LSF, frame numbers and gaps, LICH, EOS/EoT, deviation, eye SNR and raw
BER, cross-checks m17-demod's payloads against m17.py's, and writes WAVs to .scratchpad/m17_listen/.
"""
import argparse
import os
import shutil
import subprocess
import sys
import time

import numpy as np
import soundfile as sf

import m17
import sdr
from tx_lowfreq import GAIN

RATE = sdr.SDR_RATE
OFFSET = sdr.OFFSET
CHUNK = RATE // 10  # 0.1 s
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.scratchpad/m17_listen")
DEMOD_COUNTS_PER_HZ = 9.08


def channel_snr_db(iq):
    X = np.abs(np.fft.fft(iq)) ** 2
    f = np.fft.fftfreq(len(iq), 1 / RATE)
    sig = X[np.abs(f - OFFSET) < 8000].mean()
    ref = X[(f - OFFSET > 25000) & (f - OFFSET < 60000)].mean()
    return 10 * np.log10(sig / ref)


def listen(freq_hz, timeout_s, thresh_db=10.0):
    cmd = ["hackrf_transfer", "-r", "-", "-f", str(int(freq_hz - OFFSET)), "-s", str(RATE),
           "-l", str(GAIN[0]), "-g", str(GAIN[1]), "-a", "0"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    pre, rec, quiet, t0, peak = [], None, 0, time.time(), 0
    print(f"listening on {freq_hz / 1e6:.4f} MHz (HackRF LNA {GAIN[0]} VGA {GAIN[1]}), up to {timeout_s:.0f} s ...", flush=True)
    try:
        while time.time() - t0 < timeout_s:
            raw = proc.stdout.read(2 * CHUNK)
            if len(raw) < 2 * CHUNK:
                break
            b = np.frombuffer(raw, np.int8)
            iq = (b[0::2].astype(np.float32) + 1j * b[1::2].astype(np.float32)) / 128
            snr = channel_snr_db(iq)
            if rec is None:
                pre = (pre + [raw])[-5:]  # 0.5 s before the trigger
                if snr > thresh_db:
                    rec, t_on = list(pre), time.time()
                    print(f"carrier detected ({snr:.0f} dB above the adjacent band), recording ...", flush=True)
            else:
                rec.append(raw)
                peak = max(peak, int(np.max(np.abs(b))))
                quiet = quiet + 1 if snr < thresh_db else 0
                if quiet >= 5:
                    dur = time.time() - t_on - 0.5
                    if dur < 0.5:  # a blip, keep waiting
                        print(f"  ignored a {dur:.1f} s blip", flush=True)
                        rec, quiet = None, 0
                        continue
                    print(f"carrier gone after {dur:.1f} s (peak |IQ| {peak} of 127)", flush=True)
                    return b"".join(rec)
                if len(rec) > 900:
                    print("transmission longer than 90 s, stopping the recording", flush=True)
                    return b"".join(rec)
    finally:
        # hackrf_transfer blocks writing to a full pipe and then ignores SIGTERM: close our end first and
        # kill it if it does not exit
        proc.stdout.close()
        proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--freq", type=float, default=145.4125)
    ap.add_argument("--timeout", type=float, default=600)
    ap.add_argument("--m17-demod", dest="demod", default=os.environ.get("M17_DEMOD") or shutil.which("m17-demod"))
    ap.add_argument("--c2dec", default=os.environ.get("C2DEC") or shutil.which("c2dec"))
    args = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    p = lambda n: os.path.join(OUT, n)

    raw = listen(args.freq * 1e6, args.timeout)
    if raw is None:
        print("no transmission detected")
        return 1
    b = np.frombuffer(raw, np.int8)
    iq = (b[0::2].astype(np.float32) + 1j * b[1::2].astype(np.float32)) / 128
    iq *= np.exp(-2j * np.pi * OFFSET * np.arange(len(iq)) / RATE).astype(np.complex64)
    bb = sdr.fm_demod(iq, audio_rate=m17.FS, chan_bw=16000).astype(np.float64)
    np.save(p("baseband_48k.npy"), bb)

    rx = m17.Receiver(bb).run()
    if rx["lsf"] is None:
        print("m17.py: no M17 LSF found (FM demod saved to baseband_48k.npy)")
        sf.write(p("fm_audio_48k.wav"), (bb / 5000).astype(np.float32), m17.FS)
        return 1
    l, frames = rx["lsf"], rx["frames"]
    fns = [f["fn"] for f in frames]
    gaps = [(a, b2) for a, b2 in zip(fns, fns[1:]) if b2 != a + 1]
    lich_ok = sum(1 for f in frames if f["lich_cnt"] == f["fn"] % 6 and f["lich"] == l["raw"][5 * (f["fn"] % 6): 5 * (f["fn"] % 6) + 5])
    levels, snr = m17.eye_stats(rx["sym_values"], rx["outer_hz"])
    print(f"m17.py: LSF {l['src']} -> {l['dst']}, TYPE 0x{l['type']:04x}, CRC {'ok' if l['crc_ok'] else 'BAD'}")
    print(f"  frames {len(frames)} (FN {fns[0] if fns else '-'}..{fns[-1] if fns else '-'}), gaps {gaps[:5]}, "
          f"LICH ok {lich_ok}/{len(frames)}, EOS {frames[-1]['eos'] if frames else None}, EoT {rx['eot']}")
    print(f"  voice {len(frames) * 0.04:.2f} s, carrier offset {rx.get('carrier_offset_hz', 0):+.0f} Hz")
    print("  levels (Hz): " + "  ".join(f"{k:+d}: {v:+.0f}" for k, v in sorted(levels.items())) +
          f"   eye SNR {snr:.1f} dB   pre-FEC BER {rx['pre_fec_errors'] / max(rx['bits'], 1):.2e}")
    payloads = {f["fn"]: f["payload"] for f in frames}
    open(p("payloads.bin"), "wb").write(b"".join(f["payload"] for f in frames))

    if args.c2dec:
        subprocess.run([args.c2dec, "3200", p("payloads.bin"), p("audio_8k.raw")], check=True, capture_output=True)
        a = np.fromfile(p("audio_8k.raw"), np.int16).astype(np.float32) / 32768
        sf.write(p("decoded_m17py_c2dec_8k.wav"), a, 8000)
        frames20 = a[: len(a) // 160 * 160].reshape(-1, 160)
        rms_db = 20 * np.log10(np.sqrt(np.mean(frames20 ** 2, axis=1)) + 1e-9)
        print(f"  decoded audio {len(a) / 8000:.2f} s: speech level p50 {np.percentile(rms_db, 50):.1f} dBFS, "
              f"p95 {np.percentile(rms_db, 95):.1f} dBFS, peak {20 * np.log10(np.max(np.abs(a)) + 1e-9):.1f} dBFS")

    if args.demod:
        np.clip(bb * DEMOD_COUNTS_PER_HZ, -32767, 32767).astype(np.int16).tofile(p("baseband_48k.raw"))
        dump = p("m17demod_payloads.bin")
        if os.path.exists(dump):
            os.remove(dump)
        with open(p("baseband_48k.raw"), "rb") as fi, open(p("m17demod_8k.raw"), "wb") as fo:
            res = subprocess.run([args.demod, "-l"], stdin=fi, stdout=fo, stderr=subprocess.PIPE,
                                 env=dict(os.environ, M17_DUMP_PAYLOADS=dump))
        log = res.stderr.decode(errors="replace").replace("\r", "\n")
        lsf = [x for x in log.splitlines() if x.startswith("SRC:")]
        print("m17-demod: LSF", lsf[0] if lsf else "none", "| EOS", "EOS" in log)
        if os.path.exists(dump):
            d = open(dump, "rb").read()
            recs = [(int.from_bytes(d[i: i + 2], "big"), d[i + 2: i + 18]) for i in range(0, len(d) - 17, 18)]
            eos = next((k for k, (fn, _) in enumerate(recs) if fn & 0x8000), len(recs) - 1)
            recs = recs[: eos + 1]
            same = sum(1 for fn, pl in recs if payloads.get(fn & 0x7FFF) == pl)
            print(f"  m17-demod frames {len(recs)} up to EOS, identical to m17.py's payloads: {same}/{len(recs)}")
        a = np.fromfile(p("m17demod_8k.raw"), np.int16).astype(np.float32) / 32768
        sf.write(p("decoded_m17demod_8k.wav"), a, 8000)
    print("files:", os.path.abspath(OUT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
