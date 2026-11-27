"""M17 stream-mode receiver for validating the radio's M17 TX (FM-demodulated baseband in, frames out).

Written from the M17 specification (Part I, v3.0.0-draft), independently of libm17, which the firmware
uses to build the frames: a frame that decodes here with a valid LSF CRC, the right callsigns and the
payload bytes the host sent shows both sides follow the spec.

Pipeline: 48 kHz deviation-in-Hz baseband -> RRC matched filter (alpha 0.5) -> per-frame sync search
(re-timed every 40 ms) -> symbol slicing -> derandomize -> deinterleave -> depuncture -> Viterbi (soft) ->
LSF / LICH (Golay) / stream frames. Also reports deviation, eye SNR and the pre-FEC bit error rate.
"""
import numpy as np

FS = 48000
SPS = 10
SYM_PER_FRAME = 192
FRAME = SYM_PER_FRAME * SPS

# dibit (MSB, LSB) <-> symbol, spec table 1.1
DIBIT_TO_SYM = {0b01: 3, 0b00: 1, 0b10: -1, 0b11: -3}
SYNC = {"LSF": 0x55F7, "STR": 0xFF5D, "PKT": 0x75FF, "BERT": 0xDF55}
EOT = 0x555D
RAND = bytes([0xD6, 0xB5, 0xE2, 0x30, 0x82, 0xFF, 0x84, 0x62, 0xBA, 0x4E, 0x96, 0x90, 0xD8, 0x98, 0xDD, 0x5D,
              0x0C, 0xC8, 0x52, 0x43, 0x91, 0x1D, 0xF8, 0x6E, 0x68, 0x2F, 0x35, 0xDA, 0x14, 0xEA, 0xCD, 0x76,
              0x19, 0x8D, 0xD5, 0x80, 0xD1, 0x33, 0x87, 0x13, 0x57, 0x18, 0x2D, 0x29, 0x78, 0xC3])
P1 = [1] + [1, 0, 1, 1] * 15
P2 = [1] * 11 + [0]
CHARS = " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-/."
# Golay(24,12) parity part of G = [I12 | P], rows for data bits MSB first (spec appendix D)
GOLAY_P = [0xC75, 0x63B, 0xF68, 0x7B4, 0x3DA, 0xD99, 0x6CD, 0x367, 0xDC6, 0xA97, 0x93E, 0x8EB]


def word_symbols(w16):
    return [DIBIT_TO_SYM[(w16 >> (14 - 2 * i)) & 3] for i in range(8)]


def bits_of(data, n=None):
    b = np.unpackbits(np.frombuffer(bytes(data), np.uint8))
    return b if n is None else b[:n]


def bytes_of(bits):
    return np.packbits(np.asarray(bits, np.uint8)).tobytes()


RAND_BITS = bits_of(RAND)
QPP = np.array([(45 * x + 92 * x * x) % 368 for x in range(368)])  # type-4 bit x = type-3 bit QPP[x]


def crc16(data):
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x5935) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def golay_encode(d12):
    p = 0
    for i in range(12):
        if d12 & (1 << (11 - i)):
            p ^= GOLAY_P[i]
    return (d12 << 12) | p


GOLAY_CODEWORDS = np.array([golay_encode(d) for d in range(4096)], dtype=np.int64)
_GOLAY_BITS = ((GOLAY_CODEWORDS[:, None] >> np.arange(23, -1, -1)) & 1).astype(np.int8)


def golay_decode(bits24):
    """Nearest codeword (hard decision). Returns (12-bit data, number of corrected bits)."""
    d = np.sum(_GOLAY_BITS != np.asarray(bits24, np.int8)[None, :], axis=1)
    i = int(np.argmin(d))
    return i, int(d[i])


def conv_encode(bits):
    """Rate 1/2, K=5: G1 = 1 + D^3 + D^4, G2 = 1 + D + D^2 + D^4, outputs read alternately; 4 tail bits."""
    s = [0, 0, 0, 0]  # s[0] = previous input (D), ...
    out = []
    for u in list(bits) + [0, 0, 0, 0]:
        out.append(u ^ s[2] ^ s[3])
        out.append(u ^ s[0] ^ s[1] ^ s[3])
        s = [u] + s[:3]
    return np.array(out, np.uint8)


def puncture(bits, pattern):
    return np.array([b for i, b in enumerate(bits) if pattern[i % len(pattern)]], np.uint8)


def depuncture(soft, pattern, n_out):
    """Insert erasures (0.0) where bits were punctured."""
    out = np.zeros(n_out)
    k = 0
    for i in range(n_out):
        if pattern[i % len(pattern)]:
            out[i] = soft[k]
            k += 1
    assert k == len(soft), (k, len(soft))
    return out


def viterbi(soft, n_bits):
    """Soft Viterbi for conv_encode(). soft: +1 means bit 1, -1 bit 0, 0 erasure. Returns n_bits (tail dropped)."""
    n_steps = len(soft) // 2
    INF = 1e18
    metric = np.full(16, INF)
    metric[0] = 0
    prev = np.zeros((n_steps, 16), np.int16)
    bit_in = np.zeros((n_steps, 16), np.int8)
    # state = (s0, s1, s2, s3) packed as s0 | s1<<1 | s2<<2 | s3<<3
    trans = []
    for st in range(16):
        s = [(st >> i) & 1 for i in range(4)]
        for u in (0, 1):
            o1 = u ^ s[2] ^ s[3]
            o2 = u ^ s[0] ^ s[1] ^ s[3]
            ns = u | (s[0] << 1) | (s[1] << 2) | (s[2] << 3)
            trans.append((st, u, ns, 2 * o1 - 1, 2 * o2 - 1))
    trans = np.array(trans)
    src, uin, dst, e1, e2 = (trans[:, i] for i in range(5))
    for t in range(n_steps):
        r1, r2 = soft[2 * t], soft[2 * t + 1]
        cand = metric[src] - (r1 * e1 + r2 * e2)  # correlation metric
        new = np.full(16, INF)
        for k in np.argsort(cand):  # small loop: 32 transitions
            d = dst[k]
            if cand[k] < new[d]:
                new[d] = cand[k]
                prev[t, d] = src[k]
                bit_in[t, d] = uin[k]
        metric = new
    st = 0 if metric[0] < INF else int(np.argmin(metric))  # tail bits drive the encoder back to state 0
    bits = np.zeros(n_steps, np.uint8)
    for t in range(n_steps - 1, -1, -1):
        bits[t] = bit_in[t, st]
        st = prev[t, st]
    return bits[:n_bits]


def decode_callsign(b6):
    v = int.from_bytes(bytes(b6), "big")
    if v == 0xFFFFFFFFFFFF:
        return "@ALL"
    prefix = ""
    if v >= 40 ** 9:
        prefix, v = "#", v - 40 ** 9
    s = ""
    while v:
        s += CHARS[v % 40]
        v //= 40
    return prefix + s


def rrc_taps(alpha=0.5, sps=SPS, span=8):
    t = np.arange(-span * sps // 2, span * sps // 2 + 1) / sps
    h = np.zeros_like(t)
    for i, x in enumerate(t):
        if abs(x) < 1e-12:
            h[i] = 1 - alpha + 4 * alpha / np.pi
        elif abs(abs(4 * alpha * x) - 1) < 1e-12:
            h[i] = alpha / np.sqrt(2) * ((1 + 2 / np.pi) * np.sin(np.pi / (4 * alpha)) + (1 - 2 / np.pi) * np.cos(np.pi / (4 * alpha)))
        else:
            h[i] = (np.sin(np.pi * x * (1 - alpha)) + 4 * alpha * x * np.cos(np.pi * x * (1 + alpha))) / (np.pi * x * (1 - (4 * alpha * x) ** 2))
    return h / np.sum(h) * sps  # DC gain of each polyphase branch ~1


def soft_bits_from_symbols(sym):
    """Normalized symbols (+-1, +-3) -> 368 soft bits in [-1, 1] (MSB, LSB per symbol), +1 = bit 1."""
    sym = np.asarray(sym, float)
    msb = np.clip(-sym, -1, 1)  # negative symbols have MSB 1
    lsb = np.clip(np.abs(sym) - 2, -1, 1)  # outer symbols have LSB 1
    return np.ravel(np.column_stack([msb, lsb]))


def _type3_soft(sym):
    """184 payload symbols -> derandomized, deinterleaved soft type-3 bits."""
    soft = soft_bits_from_symbols(sym)
    soft = soft * (1 - 2 * RAND_BITS[:368].astype(float))  # XOR with the randomizer
    t3 = np.zeros(368)
    t3[QPP] = soft  # type-4 bit x came from type-3 bit QPP[x]
    return t3


def decode_lsf(sym):
    t3 = _type3_soft(sym)
    soft = depuncture(t3, P1, 488)
    bits = viterbi(soft, 240)
    raw = bytes_of(bits)
    reenc = puncture(conv_encode(bits), P1)
    errs = int(np.sum(reenc != (t3 > 0)))
    lsf = dict(dst=decode_callsign(raw[0:6]), src=decode_callsign(raw[6:12]), type=int.from_bytes(raw[12:14], "big"),
               meta=raw[14:28], crc_ok=crc16(raw[:28]) == int.from_bytes(raw[28:30], "big"), raw=raw)
    return lsf, errs


def decode_stream(sym):
    t3 = _type3_soft(sym)
    hard = (t3 > 0).astype(np.uint8)
    lich_bits, lich_fix = [], 0
    for i in range(4):
        d, fixed = golay_decode(hard[24 * i: 24 * i + 24])
        lich_fix += fixed
        lich_bits += [(d >> (11 - k)) & 1 for k in range(12)]
    lich = bytes_of(lich_bits)
    soft = depuncture(t3[96:], P2, 296)
    bits = viterbi(soft, 144)
    reenc = puncture(conv_encode(bits), P2)
    errs = int(np.sum(reenc != hard[96:])) + lich_fix
    raw = bytes_of(bits)
    fn = int.from_bytes(raw[:2], "big")
    return dict(fn=fn & 0x7FFF, eos=bool(fn & 0x8000), payload=raw[2:18], lich=lich[:5], lich_cnt=lich[5] >> 5), errs


class Receiver:
    def __init__(self, baseband_hz, fs=FS):
        assert fs == FS
        x = np.asarray(baseband_hz, float)
        # unity DC gain on the continuous signal, so symbol centres read out in Hz of deviation. The carrier
        # offset (DC) is removed per frame in run(), from the preamble and the known sync symbols.
        self.mf = np.convolve(x, rrc_taps() / SPS, mode="same")

    def _corr(self, start, pattern, dc=0.0):
        """Normalized correlation of 8 symbols at start, start+10, ... with a sync pattern."""
        idx = start + SPS * np.arange(8)
        if idx[-1] >= len(self.mf) or start < 0:
            return 0.0, None
        v = self.mf[idx] - dc
        p = np.array(pattern, float)
        c = np.dot(v, p) / (np.linalg.norm(v) * np.linalg.norm(p) + 1e-9)
        return c, v

    def find_lsf(self):
        """Position of the LSF sync burst (searched across the whole capture)."""
        p = np.array(word_symbols(SYNC["LSF"]), float)
        kern = np.zeros(SPS * 7 + 1)
        kern[::SPS] = p[::-1]
        # local DC removal (1 frame window) so a carrier offset does not bias the search
        x = self.mf - np.convolve(self.mf, np.ones(FRAME) / FRAME, mode="same")
        num = np.convolve(x, kern, mode="valid")
        en = np.sqrt(np.convolve(x ** 2, (kern != 0).astype(float), mode="valid")) * np.linalg.norm(p)
        c = num / (en + 1e-9)
        # the preamble (+3 -3 ...) also correlates with parts of the sync; require the following frame to be a STR or EOT too
        for t in np.argsort(-c)[:200]:
            if c[t] < 0.8:
                break
            nxt = max(self._corr(t + FRAME + dt, word_symbols(SYNC["STR"]))[0] for dt in range(-3, 4))
            if nxt > 0.8:
                return int(t)
        return None

    def run(self):
        out = dict(lsf=None, frames=[], eot=False, sym_values=[], pre_fec_errors=0, bits=0)
        t = self.find_lsf()
        if t is None:
            return out
        sync = word_symbols(SYNC["LSF"])
        kind = "LSF"
        # the preamble (+3 -3 ...) right before the LSF has zero mean: initial carrier offset estimate
        dc = float(np.mean(self.mf[max(0, t - FRAME): t])) if t > SPS else 0.0
        out["carrier_offset_hz"] = dc
        while True:
            # re-time on this frame's sync burst
            best = max(((self._corr(t + dt, sync, dc)[0], t + dt) for dt in range(-3, 4)), key=lambda a: a[0])
            c, t = best
            if c < 0.6:
                break
            pl = self.mf[t + SPS * np.arange(8, SYM_PER_FRAME)]
            if len(pl) < SYM_PER_FRAME - 8:
                break
            # sync symbols are known: least-squares fit of level and offset, smoothed across frames
            sv = self.mf[t + SPS * np.arange(8)]
            a, d = np.linalg.lstsq(np.column_stack([np.array(sync, float), np.ones(8)]), sv, rcond=None)[0]
            dc = 0.7 * dc + 0.3 * d
            outer = 3 * a
            sym = (pl - dc) / outer * 3
            out["sym_values"].append(np.concatenate([sv, pl]) - dc)
            out.setdefault("outer_hz", []).append(outer)
            if kind == "LSF":
                out["lsf"], e = decode_lsf(sym)
            else:
                fr, e = decode_stream(sym)
                fr["sym_err"] = e
                fr["t"] = t / FS
                out["frames"].append(fr)
                if fr["eos"]:
                    c_eot = max(self._corr(t + FRAME + dt, word_symbols(EOT))[0] for dt in range(-3, 4))
                    out["eot"] = c_eot > 0.8
                    out["pre_fec_errors"] += e
                    out["bits"] += 368
                    break
            out["pre_fec_errors"] += e
            out["bits"] += 368
            t += FRAME
            sync = word_symbols(SYNC["STR"])
            kind = "STR"
        return out


def eye_stats(sym_values, outer_hz):
    """Deviation of the four levels and eye SNR (signal power / mean squared distance to the nearest level)."""
    v = np.concatenate(sym_values)
    o = np.median(outer_hz)
    levels = np.array([-3, -1, 1, 3]) * o / 3
    near = levels[np.argmin(np.abs(v[:, None] - levels[None, :]), axis=1)]
    lv = {int(round(L / o * 3)): float(np.mean(v[near == L])) for L in levels if np.any(near == L)}
    snr = 10 * np.log10(np.mean(near ** 2) / np.mean((v - near) ** 2))
    return lv, snr


# ---- self test of the decoder against its own encoder (used by m17_tx_test.py --selftest)
def encode_frame_symbols(kind, lsf_bytes=None, lich_cnt=0, fn=0, payload=None):
    if kind == "LSF":
        t3 = puncture(conv_encode(bits_of(lsf_bytes)), P1)
        sync = SYNC["LSF"]
    else:
        chunk = lsf_bytes[5 * lich_cnt: 5 * lich_cnt + 5] + bytes([lich_cnt << 5])
        lb = bits_of(chunk)
        lich = []
        for i in range(4):
            d = int("".join(map(str, lb[12 * i: 12 * i + 12])), 2)
            cw = golay_encode(d)
            lich += [(cw >> (23 - k)) & 1 for k in range(24)]
        t3 = np.concatenate([np.array(lich, np.uint8), puncture(conv_encode(bits_of(fn.to_bytes(2, "big") + payload)), P2)])
        sync = SYNC["STR"]
    t4 = t3[QPP] ^ RAND_BITS[:368]
    syms = word_symbols(sync) + [DIBIT_TO_SYM[(t4[2 * i] << 1) | t4[2 * i + 1]] for i in range(184)]
    return syms


def make_lsf(src, dst, type_=0x0005):
    def enc(cs):
        if cs == "@ALL":
            return (0xFFFFFFFFFFFF).to_bytes(6, "big")
        v = 0
        for ch in reversed(cs.upper()):
            v = v * 40 + max(CHARS.find(ch), 0)
        return v.to_bytes(6, "big")

    body = enc(dst) + enc(src) + type_.to_bytes(2, "big") + bytes(14)
    return body + crc16(body).to_bytes(2, "big")


def modulate(symbols, outer_hz=2400.0):
    """Symbols -> 48 kHz baseband in Hz (impulses through the RRC), for the self test."""
    up = np.zeros(len(symbols) * SPS)
    up[::SPS] = np.asarray(symbols, float) * outer_hz / 3
    return np.convolve(up, rrc_taps(), mode="same")
