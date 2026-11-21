"""Shared TX-capture routine: play PCM through the radio (Opus over the link) and FM-demod it back."""
import time
import numpy as np
from kv4p import BleRadio, SerialRadio, encode_opus_frames, SAMPLE_RATE
import sdr, analyze


def open_radio(transport="ble", high=False):
    r = BleRadio() if transport == "ble" else SerialRadio()
    if transport == "ble":
        r.connect()
    else:
        time.sleep(2.5)
    r.verbose = False
    r.config(high=high)
    t0 = time.time()
    while r.version is None and time.time() - t0 < 25:
        time.sleep(0.05)
    if r.version is None:
        raise RuntimeError("no VERSION")
    return r


def tx_capture(r, pcm, freq, frame_ms=20, bitrate=None, jitter_ms=0.0, pre_ptt_s=0.15,
               tail_s=0.25, packets=None, gain_db=(8, 10)):
    fs = SAMPLE_RATE
    pkts = packets if packets is not None else encode_opus_frames(pcm, frame_ms=frame_ms, bitrate=bitrate)
    dur = len(pkts) * frame_ms / 1000
    cap = sdr.Capture(freq * 1e6, dur + 2.2, lna=gain_db[0], vga=gain_db[1]).start()
    time.sleep(0.8)
    r.ptt(True)
    t_ptt = time.time()
    time.sleep(pre_ptt_s)
    rng = np.random.default_rng(1)
    start = time.time()
    for i, p in enumerate(pkts):
        target = start + i * frame_ms / 1000 + abs(rng.normal(0, jitter_ms / 1000))
        while time.time() < target:
            time.sleep(0.0005)
        r.send(7, p)
    time.sleep(tail_s)
    r.ptt(False)
    iq = cap.wait()
    pw = sdr.channel_power_db(iq, block=0.005)
    keyed = np.nonzero(pw > pw.max() - 20)[0]
    audio = sdr.fm_demod(iq, audio_rate=fs)
    k0, k1 = keyed[0] * int(0.005 * fs), (keyed[-1] + 1) * int(0.005 * fs)
    return audio[k0:k1], dict(keyed_s=len(keyed) * 0.005, pkts=len(pkts))


def locate(audio, ref, fs=SAMPLE_RATE):
    """Cross-correlate to find where `ref` starts inside `audio`."""
    from scipy import signal
    c = np.abs(signal.correlate(audio - np.mean(audio), ref.astype(np.float64), mode="valid", method="fft"))
    # first strong match (the reference may repeat later in the signal)
    return int(np.nonzero(c > 0.7 * c.max())[0][0])
