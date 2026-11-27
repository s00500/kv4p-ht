"""M17 interop with real speech: TTS -> Codec2 3200 (c2enc) -> radio (M17_START / VOICE / END, like the app)
-> HackRF -> two independent decoders:
  * m17.py (this harness, written from the spec)
  * m17-demod from m17-cxx-demod (reference implementation; also decodes the Codec2 audio)
The over-the-air audio from m17-demod is compared with c2dec of the transmitted bitstream: if every frame
arrives intact the two are sample-identical. WAVs for listening go to .scratchpad/m17_interop/.

  python m17_interop_test.py [ble|usb] [--text "..."] [--m17-demod PATH] [--c2enc PATH] [--c2dec PATH] [--reuse]

For a bit-exact check of what m17-demod decodes, patch apps/m17-demod.cpp to append the 18-byte
FN + payload of each stream frame to the file named by $M17_DUMP_PAYLOADS (top of demodulate_audio()).

The tool paths default to $M17_DEMOD, $C2ENC, $C2DEC, then PATH. Build them with:
  codec2:        cmake -S codec2 -B build && cmake --build build --target c2enc c2dec
                 cmake --install build --prefix PREFIX
  m17-cxx-demod: cmake -S m17-cxx-demod -B build -DCMAKE_PREFIX_PATH=PREFIX -DCMAKE_CXX_FLAGS=-IPREFIX/include
                 cmake --build build
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import time

import numpy as np
import soundfile as sf
from scipy import signal

import m17
import m17_tx_test

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.scratchpad/m17_interop")
DEMOD_COUNTS_PER_HZ = 9.08  # m17-mod's output level: 2400 Hz outer deviation ~ 21800 counts
TEXT = ("This is O E 1 L B S testing M 17 digital voice from the K V 4 P radio. "
        "The quick brown fox jumps over the lazy dog. One, two, three, four, five.")


def tool(name, env, given):
    path = given or os.environ.get(env) or shutil.which(name)
    if not path or not os.path.exists(path):
        sys.exit(f"{name} not found: pass its path or set ${env}")
    return path


def tts_8k(text, path):
    """macOS `say` -> 8 kHz mono s16 raw."""
    with tempfile.TemporaryDirectory() as d:
        aiff = os.path.join(d, "s.aiff")
        subprocess.run(["say", "-o", aiff, text], check=True)
        x, fs = sf.read(aiff, dtype="float64")
    if x.ndim > 1:
        x = x.mean(axis=1)
    g = np.gcd(int(fs), 8000)
    y = signal.resample_poly(x, 8000 // g, int(fs) // g)
    y = y / (np.max(np.abs(y)) + 1e-9) * 0.5  # -6 dBFS peak
    pcm = (y * 32767).astype(np.int16)
    pcm.tofile(path)
    return pcm


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("transport", nargs="?", default="ble")
    ap.add_argument("--text", default=TEXT)
    ap.add_argument("--src", default="OE1LBS")
    ap.add_argument("--m17-demod", dest="demod")
    ap.add_argument("--c2enc")
    ap.add_argument("--c2dec")
    ap.add_argument("--reuse", action="store_true", help="re-analyse the last capture, no TX")
    args = ap.parse_args()
    demod = tool("m17-demod", "M17_DEMOD", args.demod)
    c2enc = tool("c2enc", "C2ENC", args.c2enc)
    c2dec = tool("c2dec", "C2DEC", args.c2dec)
    os.makedirs(OUT, exist_ok=True)
    p = lambda name: os.path.join(OUT, name)

    if args.reuse:  # analyse the last transmission again
        pcm = np.fromfile(p("speech_8k.raw"), np.int16)
        sent = open(p("sent.bin"), "rb").read()
        pays = [sent[i: i + 16] for i in range(0, len(sent), 16)]
        ok = None
    else:
        pcm = tts_8k(args.text, p("speech_8k.raw"))
        subprocess.run([c2enc, "3200", p("speech_8k.raw"), p("speech.bin")], check=True)  # .bin: no header
        bits = open(p("speech.bin"), "rb").read()
        bits += bytes(8) * (len(bits) // 8 % 2)  # whole 40 ms payloads
        pays = [bits[i: i + 16] for i in range(0, len(bits), 16)]
        open(p("sent.bin"), "wb").write(b"".join(pays))
        subprocess.run([c2dec, "3200", p("sent.bin"), p("ref_8k.raw")], check=True)
        print(f"speech {len(pcm) / 8000:.1f} s -> {len(pays)} payloads")

        from txlib import open_radio

        r = open_radio(args.transport)
        r.group(m17_tx_test.F, bw=1)
        time.sleep(0.8)
        r.filters(False, False, False)
        time.sleep(0.5)
        ok = m17_tx_test.one_tx(r, argparse.Namespace(src=args.src, seconds=0), None, None, None, pays)
        r.close()
        print("m17.py receiver:", "PASS" if ok else "FAIL")

    bb = np.load(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.scratchpad/sdr/m17_bb.npy"))
    base = np.clip(bb * DEMOD_COUNTS_PER_HZ, -32767, 32767).astype(np.int16)
    base.tofile(p("baseband_48k.raw"))
    dump = p("m17demod_payloads.bin")
    if os.path.exists(dump):
        os.remove(dump)
    with open(p("baseband_48k.raw"), "rb") as fi, open(p("air_8k.raw"), "wb") as fo:
        res = subprocess.run([demod, "-l"], stdin=fi, stdout=fo, stderr=subprocess.PIPE,
                             env=dict(os.environ, M17_DUMP_PAYLOADS=dump))
    log = res.stderr.decode(errors="replace").replace("\r", "\n")
    lsf = [l for l in log.splitlines() if l.startswith("SRC:")]
    print("m17-demod LSF:", lsf[0] if lsf else "none")
    print("m17-demod EOS seen:", "EOS" in log)

    # bit-exact check of what m17-demod decoded (needs the M17_DUMP_PAYLOADS patch, see the README)
    frames_ok = None
    if os.path.exists(dump):
        d = open(dump, "rb").read()
        recs = [(int.from_bytes(d[i: i + 2], "big"), d[i + 2: i + 18]) for i in range(0, len(d) - 17, 18)]
        # m17-demod keeps decoding the EoT marker and noise as frames after EOS: stop at the EOS frame
        eos = next((k for k, (fn, _) in enumerate(recs) if fn & 0x8000), len(recs) - 1)
        recs = recs[: eos + 1]
        fns = [fn & 0x7FFF for fn, _ in recs]
        exact = sum(1 for fn, (_, pl) in zip(fns, recs) if fn < len(pays) and pays[fn] == pl)
        contiguous = fns == list(range(fns[0], fns[0] + len(fns))) if fns else False
        print(f"m17-demod payloads: frames {fns[0] if fns else '-'}..{fns[-1] if fns else '-'} "
              f"({len(recs)} up to EOS), {exact} bit-exact, contiguous {contiguous}, EOS on the last sent frame "
              f"{bool(recs) and recs[-1][0] == (0x8000 | (len(pays) - 1))}")
        print("  (m17-demod skips the first ~10-16 frames while it locks, also with its own m17-mod signal)")
        frames_ok = bool(recs) and exact == len(recs) and contiguous and fns[-1] == len(pays) - 1 and fns[0] <= 20
    else:
        print("m17-demod payloads: not checked (unpatched m17-demod, no M17_DUMP_PAYLOADS output)")

    # Audio. m17-demod drops the frames it needs to lock and the Codec2 decoder is stateful, so its audio is
    # not sample-identical to c2dec of the sent bits even when every received payload is: compare the speech
    # envelopes (20 ms energy in dB) instead, and listen to the WAVs.
    air = np.fromfile(p("air_8k.raw"), np.int16).astype(float)
    ref = np.fromfile(p("ref_8k.raw"), np.int16).astype(float)
    env = lambda x: 10 * np.log10(np.mean(x[: len(x) // 160 * 160].reshape(-1, 160) ** 2, axis=1) + 1.0)
    ea, er = env(air), env(ref)
    lag = max(range(0, 40), key=lambda k: np.corrcoef(ea[: len(er) - k], er[k: len(ea) + k][: len(ea[: len(er) - k])])[0, 1]
              if min(len(ea), len(er) - k) > 50 else -1)
    n = min(len(ea), len(er) - lag)
    env_corr = float(np.corrcoef(ea[:n], er[lag: lag + n])[0, 1])
    print(f"m17-demod audio: {len(air) / 8000:.2f} s (sent {len(ref) / 8000:.2f} s), starts {lag * 20} ms late, "
          f"speech envelope correlation with c2dec of the sent bits {env_corr:.3f}")
    for name, x in (("speech_8k.wav", pcm.astype(float)), ("ref_c2dec_8k.wav", ref), ("over_the_air_m17demod_8k.wav", air)):
        sf.write(p(name), (x / 32768).astype(np.float32), 8000)
    good = (ok is not False) and bool(lsf) and args.src.upper() in lsf[0] and frames_ok is not False and env_corr > 0.95
    print("WAVs:", os.path.abspath(OUT))
    print("RESULT", "PASS" if good else "FAIL")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
