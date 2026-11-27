"""Host-side KV4P-HT protocol client (BLE or USB serial) for hardware testing.

Implements the framing in microcontroller-src/kv4p_ht_esp32_wroom_32/protocol.h:
  DE AD BE EF | cmd (1) | len (2, LE) | params
"""
import asyncio
import struct
import threading
import time

import numpy as np
import opuslib

DELIM = b"\xde\xad\xbe\xef"

# host -> radio
PTT_DOWN, PTT_UP, GROUP, FILTERS, STOP, CONFIG, TX_AUDIO, HL, RSSI, APRS = range(1, 11)
M17_START, M17_VOICE, M17_END = 0x0B, 0x0C, 0x0D
DEBUG_M17 = 0x73  # debug builds: float outer deviation in Hz
DEBUG_TONE = 0x74  # debug builds: two tones straight into the TX output (amplitudes in Hz of deviation)
# radio -> host
R_SMETER, R_PTT_DOWN, R_PTT_UP = 0x53, 0x44, 0x55
R_LOGS = {1: "I", 2: "E", 3: "W", 4: "D", 5: "T"}
R_HELLO, R_RX_AUDIO, R_VERSION, R_WINDOW = 0x06, 0x07, 0x08, 0x09
R_APRS_DONE = 0x0A
R_M17_DONE = 0x0B

BLE_SVC = "12345678-1234-5678-1234-56789abcdef0"
BLE_RX = "12345678-1234-5678-1234-56789abcdef1"  # host writes
BLE_TX = "12345678-1234-5678-1234-56789abcdef2"  # radio notifies

SAMPLE_RATE = 16000


def frame(cmd, params=b""):
    return DELIM + bytes([cmd]) + struct.pack("<H", len(params)) + params


class Parser:
    def __init__(self, cb):
        self.cb = cb
        self.buf = bytearray()

    def feed(self, data):
        self.buf += data
        while True:
            i = self.buf.find(DELIM)
            if i < 0:
                del self.buf[: max(0, len(self.buf) - 3)]
                return
            if i:
                del self.buf[:i]
            if len(self.buf) < 7:
                return
            ln = self.buf[5] | (self.buf[6] << 8)
            if ln > 2048:
                del self.buf[:4]
                continue
            if len(self.buf) < 7 + ln:
                return
            cmd = self.buf[4]
            params = bytes(self.buf[7 : 7 + ln])
            del self.buf[: 7 + ln]
            self.cb(cmd, params)


class Radio:
    """Transport-agnostic radio session. Subclasses implement _write()."""

    def __init__(self, verbose=True):
        self.verbose = verbose
        self.parser = Parser(self._on_cmd)
        self.version = None
        self.hello = 0
        self.rx_opus = []  # (t, bytes)
        self.rssi = []
        self.logs = []
        self.aprs_done = 0
        self.m17_done = []  # dicts from M17_TX_DONE
        self.window_acks = 0
        self.events = []
        self._dec = opuslib.Decoder(SAMPLE_RATE, 1)
        self._lock = threading.Lock()

    # ---- receive side
    def _on_cmd(self, cmd, p):
        t = time.time()
        with self._lock:
            if cmd == R_RX_AUDIO:
                self.rx_opus.append((t, p))
            elif cmd == R_SMETER:
                self.rssi.append((t, p[0]))
            elif cmd in R_LOGS:
                msg = p.decode("latin1", "replace")
                self.logs.append((t, msg))
                if self.verbose:
                    print(f"  [radio {R_LOGS[cmd]}] {msg}")
            elif cmd == R_HELLO:
                self.hello += 1
                if self.verbose:
                    print("  [radio] HELLO")
            elif cmd == R_VERSION:
                ver, status, win, rftype, feat = struct.unpack("<HcIIB", p[:12])
                self.version = dict(ver=ver, found=status == b"f", window=win,
                                    rf="UHF" if rftype == 1 else "VHF", features=feat)
                if self.verbose:
                    print(f"  [radio] VERSION {self.version}")
            elif cmd == R_WINDOW:
                self.window_acks += 1
            elif cmd == R_APRS_DONE:
                self.aprs_done += 1
                if self.verbose:
                    print("  [radio] APRS TX done")
            elif cmd == R_M17_DONE:
                ok, frames, under, dropped = struct.unpack("<BHHH", p[:7])
                d = dict(ok=bool(ok), frames=frames, underruns=under, dropped=dropped)
                self.m17_done.append(d)
                if self.verbose:
                    print(f"  [radio] M17 TX done {d}")
            elif cmd in (R_PTT_DOWN, R_PTT_UP):
                self.events.append((t, "physptt", cmd == R_PTT_DOWN))
            else:
                self.events.append((t, cmd, p))

    # ---- commands
    def send(self, cmd, params=b""):
        self._write(frame(cmd, params))

    def config(self, high=False):
        self.version = None
        self.send(CONFIG, bytes([1 if high else 0]))

    def group(self, freq_tx, freq_rx=None, bw=1, ctcss_tx=0, squelch=0, ctcss_rx=0):
        freq_rx = freq_tx if freq_rx is None else freq_rx
        self.send(GROUP, struct.pack("<BffBBB", bw, freq_tx, freq_rx, ctcss_tx, squelch, ctcss_rx))

    def filters(self, pre=False, high=False, low=False):
        self.send(FILTERS, bytes([(1 if pre else 0) | (2 if high else 0) | (4 if low else 0)]))

    def ptt(self, down):
        self.send(PTT_DOWN if down else PTT_UP)

    def stop(self):
        self.send(STOP)

    def set_high_power(self, high):
        self.send(HL, bytes([1 if high else 0]))

    def rssi_enable(self, on):
        self.send(RSSI, bytes([1 if on else 0]))

    def aprs(self, ax25_with_fcs):
        self.send(APRS, ax25_with_fcs)

    def m17_start(self, src, dst="@ALL", can=0):
        self.send(M17_START, struct.pack("<10s10sB", src.encode(), dst.encode(), can))

    def m17_voice(self, payloads):
        """One or more 16-byte stream payloads (40 ms of Codec2 3200 each)."""
        data = b"".join(payloads)
        assert len(data) % 16 == 0
        self.send(M17_VOICE, data)

    def m17_end(self):
        self.send(M17_END)

    def m17_debug_deviation(self, outer_hz, eq=None):
        """Outer symbol deviation (Hz) and, if given, the SA818 pre-equaliser on/off (debug firmware)."""
        self.send(DEBUG_M17, struct.pack("<f", outer_hz) + (b"" if eq is None else bytes([1 if eq else 0])))

    def debug_tone(self, f1, a1, f2=0.0, a2=0.0, seconds=3.0):
        """Key up and play f1/f2 (Hz) at a1/a2 (Hz of deviation) for `seconds`; ends with an M17_TX_DONE report."""
        self.send(DEBUG_TONE, struct.pack("<5f", f1, a1, f2, a2, seconds))

    def clear_rx(self):
        with self._lock:
            self.rx_opus.clear()
            self._dec = opuslib.Decoder(SAMPLE_RATE, 1)

    def rx_pcm(self):
        """Decode all received Opus frames to int16 PCM (16 kHz)."""
        with self._lock:
            frames = list(self.rx_opus)
        out = []
        for _, pkt in frames:
            pcm = self._dec.decode(pkt, 960)
            out.append(np.frombuffer(pcm, dtype=np.int16))
        return np.concatenate(out) if out else np.zeros(0, np.int16)


def encode_opus_frames(pcm16, frame_ms=20, bitrate=None, application=opuslib.APPLICATION_VOIP,
                       rate=SAMPLE_RATE):
    """Opus-encode int16 mono PCM into a list of packets (like the apps do)."""
    enc = opuslib.Encoder(rate, 1, application)
    if bitrate:
        enc.bitrate = bitrate
    n = rate * frame_ms // 1000
    pkts = []
    for i in range(0, len(pcm16) - n + 1, n):
        pkts.append(enc.encode(pcm16[i : i + n].astype(np.int16).tobytes(), n))
    return pkts


class SerialRadio(Radio):
    def __init__(self, port="/dev/cu.usbserial-0001", baud=115200, reset=True, **kw):
        import serial

        super().__init__(**kw)
        self.ser = serial.Serial(port, baud, timeout=0.02)
        self.raw_text = bytearray()
        if reset:
            self.ser.dtr = False
            self.ser.rts = True
            time.sleep(0.1)
            self.ser.rts = False
        self._run = True
        self._th = threading.Thread(target=self._reader, daemon=True)
        self._th.start()

    def _reader(self):
        while self._run:
            d = self.ser.read(4096)
            if d:
                self.raw_text += d
                self.parser.feed(d)

    def _write(self, data):
        self.ser.write(data)

    def close(self):
        self._run = False
        self._th.join(1)
        self.ser.close()


class BleRadio(Radio):
    """BLE client running its own asyncio loop in a background thread."""

    def __init__(self, name="KV4P-HT", **kw):
        super().__init__(**kw)
        self.name = name
        self.loop = asyncio.new_event_loop()
        self._th = threading.Thread(target=self.loop.run_forever, daemon=True)
        self._th.start()
        self.client = None
        self.mtu = None
        self.write_count = 0

    def _call(self, coro, timeout=30):
        return asyncio.run_coroutine_threadsafe(coro, self.loop).result(timeout)

    def connect(self, timeout=15):
        from bleak import BleakClient, BleakScanner

        async def go():
            dev = await BleakScanner.find_device_by_name(self.name, timeout=timeout)
            if dev is None:
                raise RuntimeError(f"BLE device {self.name} not found")
            self.client = BleakClient(dev)
            await self.client.connect()
            self.mtu = self.client.mtu_size
            await self.client.start_notify(BLE_TX, lambda _c, d: self.parser.feed(bytes(d)))

        self._call(go(), timeout + 20)
        if self.verbose:
            print(f"  [ble] connected, mtu={self.mtu}")

    def _write(self, data):
        async def w():
            await self.client.write_gatt_char(BLE_RX, data, response=False)

        self._call(w())
        self.write_count += 1

    def disconnect(self):
        if self.client:
            self._call(self.client.disconnect())

    def close(self):
        try:
            self.disconnect()
        finally:
            self.loop.call_soon_threadsafe(self.loop.stop)


# ---- Opus encoder with working ctls on arm64 (see opus_shim.c)
import ctypes as _ct
import os as _os
import subprocess as _sp

_SHIM = _os.path.abspath(_os.path.join(_os.path.dirname(__file__), "..", "..", ".scratchpad", "libopus_shim.dylib"))


def _shim():
    if not _os.path.exists(_SHIM):
        src = _os.path.join(_os.path.dirname(__file__), "opus_shim.c")
        _sp.check_call(["cc", "-O2", "-shared", "-o", _SHIM, src, "-I/opt/homebrew/include",
                        "-L/opt/homebrew/lib", "-lopus"])
    lib = _ct.CDLL(_SHIM)
    lib.shim_enc_ctl.argtypes = [_ct.c_void_p, _ct.c_int, _ct.c_int]
    return lib


OPUS_SET_BITRATE, OPUS_SET_COMPLEXITY, OPUS_SET_SIGNAL, OPUS_SET_VBR = 4002, 4010, 4024, 4006
OPUS_SET_MAX_BANDWIDTH, OPUS_SET_BANDWIDTH = 4004, 4008
SIGNAL_VOICE, SIGNAL_MUSIC = 3001, 3002


def make_encoder(rate=SAMPLE_RATE, application=opuslib.APPLICATION_VOIP, **ctls):
    """opuslib.Encoder with ctls applied via the shim: bitrate=, complexity=, signal=, vbr=."""
    enc = opuslib.Encoder(rate, 1, application)
    lib = _shim()
    st = _ct.cast(enc.encoder_state, _ct.c_void_p)
    m = dict(bitrate=OPUS_SET_BITRATE, complexity=OPUS_SET_COMPLEXITY, signal=OPUS_SET_SIGNAL,
             vbr=OPUS_SET_VBR, max_bandwidth=OPUS_SET_MAX_BANDWIDTH)
    for k, v in ctls.items():
        rc = lib.shim_enc_ctl(st, m[k], int(v))
        if rc != 0:
            raise RuntimeError(f"opus ctl {k}={v} failed: {rc}")
    return enc


def encode_opus_frames(pcm16, frame_ms=20, bitrate=None, application=opuslib.APPLICATION_VOIP,
                       rate=SAMPLE_RATE, **ctls):
    if bitrate:
        ctls["bitrate"] = bitrate
    enc = make_encoder(rate, application, **ctls)
    n = rate * frame_ms // 1000
    return [enc.encode(pcm16[i : i + n].astype(np.int16).tobytes(), n)
            for i in range(0, len(pcm16) - n + 1, n)]
