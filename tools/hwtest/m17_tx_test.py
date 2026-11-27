"""Radio M17 TX: host (stand-in for the phone app) -> M17_START / VOICE / END -> ESP32 (libm17 + RRC) -> SA818
-> HackRF -> FM demod -> m17.Receiver. Checks the LSF (CRC, callsigns), every stream frame's payload against
what was sent, frame numbers, LICH, EOS/EoT, deviation and pre-FEC BER.

  python m17_tx_test.py [ble|usb] [--seconds S] [--dev HZ[,HZ...]] [--eq on|off|both] [--src CALL] [--selftest]

--dev sets the outer-symbol deviation (debug firmware) and runs one transmission per value.
--eq switches the SA818 low-frequency pre-equaliser (debug firmware; default on).
--selftest only checks the decoder against its own encoder (no radio, no RF).
"""
import argparse
import sys
import time

import numpy as np

import m17

F = 145.4125


def selftest():
    rng = np.random.default_rng(7)
    lsf = m17.make_lsf("OE1LBS", "@ALL")
    pays = [rng.bytes(16) for _ in range(12)]
    syms = [3, -3] * 96 * 3  # preamble
    syms += m17.encode_frame_symbols("LSF", lsf)
    for i, p in enumerate(pays):
        fn = i | (0x8000 if i == len(pays) - 1 else 0)
        syms += m17.encode_frame_symbols("STR", lsf, i % 6, fn, p)
    syms += m17.word_symbols(m17.EOT) * 24 + [0] * 40
    bb = m17.modulate(syms, 2000) + 25.0  # 25 Hz carrier offset
    bb += rng.normal(0, 120, len(bb))  # noise
    rx = m17.Receiver(bb).run()
    ok = sum(1 for i, f in enumerate(rx["frames"]) if i < len(pays) and f["payload"] == pays[i] and f["fn"] == i)
    l = rx["lsf"]
    print(f"selftest: LSF {l['src']}->{l['dst']} type 0x{l['type']:04x} crc_ok={l['crc_ok']}, "
          f"frames {ok}/{len(pays)}, eos={rx['frames'][-1]['eos']}, eot={rx['eot']}, pre-FEC errors {rx['pre_fec_errors']}")
    assert l["crc_ok"] and l["src"] == "OE1LBS" and l["dst"] == "@ALL" and ok == len(pays) and rx["eot"]
    # CRC test vectors from the spec, table 2.6
    assert m17.crc16(b"") == 0xFFFF and m17.crc16(b"A") == 0x206E and m17.crc16(b"123456789") == 0x772B
    assert m17.crc16(bytes(range(256))) == 0x1C31
    print("selftest OK")


def one_tx(r, args, dev, eq, rng, pays=None):
    """One transmission of `pays` (16-byte payloads; random if None). Returns True on PASS."""
    import sdr
    from tx_lowfreq import GAIN

    if pays is None:
        pays = [rng.bytes(16) for _ in range(int(args.seconds * 25))]
    n = len(pays)
    if dev is not None or eq is not None:
        r.m17_debug_deviation(dev if dev is not None else 2000.0, eq)
        time.sleep(0.2)
    cap = sdr.Capture(F * 1e6, 1.6 + n * 0.04 + 2.0, lna=GAIN[0], vga=GAIN[1]).start()
    time.sleep(0.8)
    done0 = len(r.m17_done)
    r.m17_start(args.src, "@ALL", 0)
    start = time.time()
    for i, p in enumerate(pays):  # real time, one 40 ms payload per command, like the app's Codec2 encoder
        while time.time() < start + i * 0.04:
            time.sleep(0.001)
        r.m17_voice([p])
    r.m17_end()
    while len(r.m17_done) == done0 and time.time() - start < n * 0.04 + 6:
        time.sleep(0.01)
    done = r.m17_done[-1] if len(r.m17_done) > done0 else None
    iq = cap.wait()
    bb = sdr.fm_demod(iq, audio_rate=m17.FS, chan_bw=16000)
    np.save("../../.scratchpad/sdr/m17_bb.npy", bb)
    np.save(f"../../.scratchpad/sdr/m17_bb_dev{dev or 0:.0f}_eq{'x' if eq is None else int(eq)}.npy", bb)
    rx = m17.Receiver(bb).run()

    label = f"dev {dev:.0f} Hz" if dev is not None else "default dev"
    label += "" if eq is None else f", equaliser {'on' if eq else 'off'}"
    print(f"--- {label}: radio says {done}")
    if rx["lsf"] is None:
        print("  no LSF found")
        return False
    l = rx["lsf"]
    frames = rx["frames"]
    by_fn = {f["fn"]: f for f in frames}
    match = sum(1 for i, p in enumerate(pays) if i in by_fn and by_fn[i]["payload"] == p)
    bit_err = sum(int(np.sum(m17.bits_of(by_fn[i]["payload"]) != m17.bits_of(p))) for i, p in enumerate(pays) if i in by_fn)
    lich_ok = sum(1 for f in frames if f["lich_cnt"] == f["fn"] % 6 and f["lich"] == l["raw"][5 * (f["fn"] % 6): 5 * (f["fn"] % 6) + 5])
    levels, snr = m17.eye_stats(rx["sym_values"], rx["outer_hz"])
    ber = rx["pre_fec_errors"] / max(rx["bits"], 1)
    print(f"  LSF {l['src']} -> {l['dst']}, TYPE 0x{l['type']:04x}, CRC {'ok' if l['crc_ok'] else 'BAD'}")
    print(f"  stream frames decoded {len(frames)} (sent {n}), payload exact {match}/{n}, payload bit errors {bit_err}, "
          f"LICH ok {lich_ok}/{len(frames)}, last EOS={frames[-1]['eos'] if frames else None}, EoT={rx['eot']}")
    print(f"  levels (Hz): " + "  ".join(f"{k:+d}: {v:+.0f}" for k, v in sorted(levels.items())) +
          f"   eye SNR {snr:.1f} dB   pre-FEC BER {ber:.2e} ({rx['pre_fec_errors']}/{rx['bits']})")
    good = l["crc_ok"] and l["src"] == args.src.upper() and match == n and rx["eot"]
    print("  RESULT", "PASS" if good else "FAIL")
    return good


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("transport", nargs="?", default="ble")
    ap.add_argument("--seconds", type=float, default=4.0)
    ap.add_argument("--dev", default=None)
    ap.add_argument("--src", default="OE1LBS")
    ap.add_argument("--eq", default=None, choices=["on", "off", "both"])
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()
    if args.selftest:
        selftest()
        return
    from txlib import open_radio

    r = open_radio(args.transport)
    r.group(F, bw=1)
    time.sleep(0.8)
    r.filters(False, False, False)
    time.sleep(0.5)
    rng = np.random.default_rng(17)
    devs = [float(d) for d in args.dev.split(",")] if args.dev else [None]
    eqs = {None: [None], "on": [True], "off": [False], "both": [False, True]}[args.eq]
    results = [one_tx(r, args, d, e, rng) for d in devs for e in eqs]
    r.close()
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
