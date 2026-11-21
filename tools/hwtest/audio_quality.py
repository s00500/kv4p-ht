"""Voice quality with real speech, both directions, scored against the original recording.

TX (phone -> air): speech -> Opus (app encoder settings) -> link -> ESP32 -> SA818 TX -> HackRF -> FM demod
RX (air -> phone): speech -> HackRF FM -> SA818 RX -> ESP32 ADC -> Opus -> link -> decode

Scores:
  PESQ nb   ITU-T P.862 narrowband MOS-LQO (1.0-4.5), telephone band: the fair score for FM voice radio
  PESQ wb   P.862.2 wideband (1.0-4.6); penalises the missing 3.4-8 kHz band, so radio scores low by design
  STOI      intelligibility (0-1)
  pause     noise (hiss, hum) in the speech pauses, dB below the speech level
  skip      largest timing step: audio dropped or repeated somewhere in the clip (0-0.5 ms is jitter)
  resp      frequency response relative to 1 kHz
"codec only" is the same speech through Opus alone (no radio), the ceiling for each direction.

Input speech: macOS TTS (English Harvard sentences, German "Nordwind und Sonne") unless --file is given;
any format ffmpeg reads works. Received audio is written to .scratchpad/audio_quality/<time>/ for listening.

Usage: audio_quality.py [--transport ble|usb] [--dir tx|rx|both] [--file a.wav ...] [--flat]
Transmits briefly on 145.4125 MHz (low power).
"""
import argparse, os, subprocess, time
import numpy as np
from scipy import signal
from pesq import pesq
from pystoi import stoi
import opuslib
from kv4p import SAMPLE_RATE, encode_opus_frames
from txlib import open_radio, locate
import sdr

FS = SAMPLE_RATE
HERE = os.path.dirname(os.path.abspath(__file__))
OUT_ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".scratchpad", "audio_quality"))

TTS = {
    "en": ("Samantha", "The birch canoe slid on the smooth planks. Glue the sheet to the dark blue background. "
                       "It's easy to tell the depth of a well. These days a chicken leg is a rare dish. "
                       "Rice is often served in round bowls."),
    "de": ("Anna", "Einst stritten sich Nordwind und Sonne, wer von ihnen beiden wohl der Stärkere wäre, "
                   "als ein Wanderer, der in einen warmen Mantel gehüllt war, des Weges daherkam."),
}

ap = argparse.ArgumentParser()
ap.add_argument("--transport", default="ble")
ap.add_argument("--dir", default="both", choices=["tx", "rx", "both"])
ap.add_argument("--file", action="append", default=[])
ap.add_argument("--freq", type=float, default=145.4125)
ap.add_argument("--bw", type=int, default=1, help="1 = 25 kHz (wide), 0 = 12.5 kHz")
ap.add_argument("--tx-levels", default="-24,-12",
                help="speech peak into the encoder, dBFS. -12 is what the iOS app sends (AGC'd mic x0.25); "
                     "the firmware limits at about -23.5")
ap.add_argument("--dev", type=float, default=3000, help="RX: peak deviation of the HackRF signal, Hz")
ap.add_argument("--txvga", type=int, default=20)
ap.add_argument("--flat", action="store_true",
                help="SA818 emphasis off and no pre/de-emphasis on the HackRF (app default is emphasis on)")
args = ap.parse_args()
emph = not args.flat
EMPH_US = 750  # 2 m NBFM pre-/de-emphasis time constant


def load(path):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(FS), "-f", "s16le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.int16).astype(np.float64) / 32768


def tts(lang, out_dir):
    voice, text = TTS[lang]
    path = os.path.join(out_dir, f"tts_{lang}.wav")
    subprocess.run(["say", "-v", voice, "-o", path, "--file-format=WAVE", f"--data-format=LEI16@{FS}", text],
                   check=True)
    return path


def deemph(x, us=EMPH_US):
    alpha = 1 - np.exp(-1 / (FS * us * 1e-6))
    return signal.lfilter([alpha], [1, alpha - 1], x)


def align(rx, ref):
    """Cut the copy of `ref` out of `rx` (sample-accurate via cross-correlation)."""
    k = locate(rx, ref)
    seg = rx[k:k + len(ref)]
    if len(seg) < len(ref):
        seg = np.concatenate([seg, np.zeros(len(ref) - len(seg))])
    return seg


def score(ref, deg):
    deg = deg - np.mean(deg)
    deg = deg / (np.max(np.abs(deg)) or 1) * np.max(np.abs(ref))
    f, pxy = signal.csd(ref, deg, fs=FS, nperseg=1024)
    _, pxx = signal.welch(ref, fs=FS, nperseg=1024)
    h = 20 * np.log10(np.abs(pxy / np.maximum(pxx, 1e-20)) + 1e-12)
    h -= np.interp(1000, f, h)
    resp = {hz: float(np.interp(hz, f, h)) for hz in (200, 300, 500, 2000, 3000, 4000, 6000)}
    # pauses: 20 ms frames where the original is > 45 dB below its loudest frame
    n = FS // 50
    fr = lambda x: np.sqrt(np.mean(x[: len(x) // n * n].reshape(-1, n) ** 2, axis=1)) + 1e-12
    er, ed = fr(ref), fr(deg)
    quiet, loud = er < er.max() * 10 ** (-45 / 20), er > er.max() * 10 ** (-20 / 20)
    pause = 20 * np.log10(np.sqrt(np.mean(ed[quiet] ** 2)) / np.sqrt(np.mean(ed[loud] ** 2))) if quiet.any() else np.nan
    return dict(nb=pesq(FS, ref, deg, "nb"), wb=pesq(FS, ref, deg, "wb"), stoi=stoi(ref, deg, FS),
                pause=pause, resp=resp, skip=timing(ref, deg) / FS * 1000)


def timing(ref, deg):
    """Offset of the received copy in 0.5 s windows (samples); a step means audio was skipped or repeated."""
    lags = []
    for a in range(FS // 2, len(ref) - FS, FS // 2):
        seg = ref[a:a + FS // 2]
        if np.std(seg) < 0.02:
            continue
        w = deg[max(0, a - 800):a + FS // 2 + 800]
        c = signal.correlate(w, seg, mode="valid")
        e = np.sqrt(signal.correlate(w ** 2, np.ones(len(seg)), mode="valid") * np.sum(seg ** 2)) + 1e-12
        ncc = np.abs(c) / e
        k = int(np.argmax(ncc))
        if ncc[k] > 0.6:  # clear match only; voiced speech has look-alike peaks one pitch period away
            lags.append(k - min(a, 800))
    lags = np.array(lags)
    return int(np.max(np.abs(lags - np.median(lags)))) if len(lags) else 0


def codec_only(ref, **enc):
    pk = encode_opus_frames((ref * 32767).astype(np.int16), **enc)
    dec = opuslib.Decoder(FS, 1)
    y = np.concatenate([np.frombuffer(dec.decode(p, 960), np.int16) for p in pk]).astype(np.float64) / 32768
    return align(np.concatenate([y, np.zeros(FS // 10)]), ref)


def tx_once(r, ref, level_db):
    pcm = (ref / np.max(np.abs(ref)) * 10 ** (level_db / 20) * 32767).astype(np.int16)
    pkts = encode_opus_frames(pcm)  # libopus defaults, like the app's SimpleOpusEncoder (VOIP, auto bitrate)
    dur = len(pkts) * 0.02
    # lna/vga 24/20: lower gains add HackRF receiver noise above 2 kHz (measured; it plateaus here)
    cap = sdr.Capture(args.freq * 1e6, dur + 4.0, lna=24, vga=20).start()
    time.sleep(0.8)
    r.ptt(True)
    t0 = time.time()
    for i, p in enumerate(pkts):
        while time.time() < t0 + i * 0.02:
            time.sleep(0.0005)
        r.send(7, p)
    r.ptt(False)
    iq = cap.wait()
    audio = sdr.fm_demod(iq, audio_rate=FS).astype(np.float64)
    if emph:
        audio = deemph(audio)
    return align(audio, ref)


def rx_once(r, ref):
    t = np.concatenate([np.zeros(FS // 2), ref, np.zeros(FS // 2)])
    a48 = signal.resample_poly(t, 3, 1)
    if emph:  # 750 us pre-emphasis (6 dB/octave from 212 Hz, levelling off above 6 kHz), as a transmitter applies
        b, a = signal.bilinear([EMPH_US * 1e-6, 1], [1 / (2 * np.pi * 6000), 1], fs=48000)
        a48 = signal.lfilter(b, a, a48)
    iq = sdr.fm_modulate(a48, 48000, deviation_hz=args.dev)  # peak deviation = --dev
    r.clear_rx()
    sdr.transmit(iq, args.freq * 1e6, txvga=args.txvga)
    time.sleep(0.6)
    rx = r.rx_pcm().astype(np.float64) / 32768
    return align(rx, ref), rx


def fmt(tag, s):
    rs = " ".join(f"{hz}:{v:+.0f}" for hz, v in s["resp"].items())
    return (f"  {tag:<18} PESQ nb {s['nb']:.2f} wb {s['wb']:.2f}  STOI {s['stoi']:.3f}  "
            f"pause {s['pause']:6.1f} dB  skip {s['skip']:4.1f} ms  resp [{rs}]")


out = os.path.join(OUT_ROOT, time.strftime("%Y%m%d-%H%M%S"))
os.makedirs(out, exist_ok=True)
files = args.file or [tts("en", out), tts("de", out)]
refs = {}
for f in files:
    x = load(f)
    x = x[np.argmax(np.abs(x) > 0.01):]
    refs[os.path.splitext(os.path.basename(f))[0]] = x / np.max(np.abs(x)) * 0.9

r = open_radio(args.transport)
r.group(args.freq, bw=args.bw, squelch=0)
time.sleep(0.8)
r.filters(pre=emph)
time.sleep(0.8)
print(f"transport {args.transport}, {args.freq} MHz, bw {'25' if args.bw else '12.5'} kHz, "
      f"emphasis {'on (SA818 + 750 us on HackRF)' if emph else 'off'}; writing {out}")

for name, ref in refs.items():
    sdr.write_wav(os.path.join(out, f"{name}_ref.wav"), ref, FS, normalize=False)
    print(f"{name}: {len(ref) / FS:.1f} s")
    if args.dir in ("tx", "both"):
        print(fmt("TX codec only", score(ref, codec_only(ref))))
        for lv in [float(v) for v in args.tx_levels.split(",")]:
            y = tx_once(r, ref, lv)
            sdr.write_wav(os.path.join(out, f"{name}_tx_{lv:+.0f}dBFS.wav"), y, FS)
            print(fmt(f"TX in {lv:+.0f} dBFS", score(ref, y)), flush=True)
            time.sleep(1.0)
    if args.dir in ("rx", "both"):
        print(fmt("RX codec only", score(ref, codec_only(ref, bitrate=24000, complexity=3))))
        y, raw = rx_once(r, ref)
        sdr.write_wav(os.path.join(out, f"{name}_rx_{args.dev:.0f}Hz.wav"), y, FS, normalize=False)
        pk = 20 * np.log10(np.max(np.abs(y)) + 1e-9)
        print(fmt(f"RX {args.dev:.0f} Hz dev", score(ref, y)) + f"  peak {pk:.1f} dBFS", flush=True)
r.close()
