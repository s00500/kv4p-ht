"""Minimal AX.25 UI-frame builder (with FCS) for APRS tests."""


def _addr(call, last=False, h=False):
    call, _, ssid = call.partition("-")
    b = bytearray((c << 1) for c in call.upper().ljust(6).encode()[:6])
    b.append(0x60 | ((int(ssid or 0) & 0x0F) << 1) | (0x80 if h else 0) | (1 if last else 0))
    return bytes(b)


def crc_x25(data):
    crc = 0xFFFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8408 if crc & 1 else crc >> 1
    return crc ^ 0xFFFF


def ui_frame(src, dst, path, info):
    addrs = [dst, src] + list(path)
    out = b"".join(_addr(a, last=(i == len(addrs) - 1)) for i, a in enumerate(addrs))
    out += b"\x03\xf0" + (info.encode() if isinstance(info, str) else info)
    fcs = crc_x25(out)
    return out + bytes([fcs & 0xFF, fcs >> 8])


def afsk(frame, rate=48000, txdelay_flags=40, tail_flags=4, amp=0.9):
    """Bell 202 AFSK (NRZI, bit stuffing, flags) as float samples."""
    import numpy as np
    bits = []
    def put_byte(b, stuff, ones=[0]):
        for i in range(8):
            bit = (b >> i) & 1
            bits.append(bit)
            if stuff:
                ones[0] = ones[0] + 1 if bit else 0
                if ones[0] == 5:
                    bits.append(0); ones[0] = 0
        if not stuff: ones[0] = 0
    for _ in range(txdelay_flags): put_byte(0x7E, False)
    for b in frame: put_byte(b, True)
    for _ in range(tail_flags): put_byte(0x7E, False)
    out, phase, tone, n = [], 0.0, 1200, 0
    for k, bit in enumerate(bits):
        if bit == 0: tone = 2200 if tone == 1200 else 1200
        end = int((k + 1) * rate / 1200)
        m = end - n
        ph = phase + 2 * np.pi * tone / rate * np.arange(1, m + 1)
        out.append(amp * np.sin(ph)); phase = ph[-1]; n = end
    return np.concatenate(out)
