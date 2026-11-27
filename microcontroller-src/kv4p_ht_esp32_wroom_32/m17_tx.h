#pragma once

/*
 * M17 voice stream transmitter (stream mode, Codec2 3200 voice).
 *
 * The host sends the callsigns (COMMAND_HOST_M17_START) and then 16-byte stream payloads, each 40 ms of
 * Codec2 3200, in real time (COMMAND_HOST_M17_VOICE). The ESP32 builds the M17 frames with libm17 (LSF,
 * LICH, convolutional code, puncturing, interleaving, randomizing) and shapes the 4FSK symbols with the
 * spec's root-raised-cosine filter straight into the I2S PDM output used for voice, so the waveform never
 * goes through Opus. Building the frames here means the Android and iOS apps only need a Codec2 encoder.
 *
 * On air: preamble (long enough to cover the SA818's TX audio mute after PTT) -> LSF -> stream frames
 * (LICH counter 0..5, frame number) -> last frame with the end-of-stream bit -> EoT marker -> unkey.
 *
 * Deviation: the spec's 2.4 kHz for the outer symbols. The SA818 limits at ~2.9 kHz deviation in wide mode
 * (~1.45 kHz in narrow mode, so M17 needs the wide 25 kHz setting), and the RRC-shaped signal peaks at
 * ~1.44x the outer level, so the highest peaks are limited. Measured on air (tools/hwtest/m17_tx_test.py):
 * outer level ~2.3 kHz, eye SNR ~21 dB, 99% bandwidth 8.5 kHz and -36 dBc in the adjacent 12.5 kHz
 * channel, slightly better than an ideal unclipped M17 signal.
 *
 * The SA818's low-frequency roll-off would close the eye; M17Equalizer below compensates it.
 */

#include <Arduino.h>
#include <m17.h>
#include "globals.h"
#include "protocol.h"
#include "txAudio.h"

#define M17_SYMBOL_RATE        4800
#define M17_SPS48              10  // samples per symbol on the 48 kHz grid of libm17's rrc_taps_10
#define M17_DECIM              3   // 48 kHz grid -> 16 kHz PDM output
#define M17_RRC_TAPS           (8 * M17_SPS48 + 1)
#define M17_SAMPLES_PER_FRAME  (SYM_PER_FRA * M17_SPS48 / M17_DECIM)  // 640 samples = 40 ms
static_assert(AUDIO_SAMPLE_RATE * M17_DECIM == M17_SYMBOL_RATE * M17_SPS48, "M17 modulator assumes 16 kHz output");

// PDM full-scale units per Hz of deviation in wide mode (AFSK: 2000 -> ~2.7 kHz, limiter: 2200 -> ~2.9 kHz).
#define M17_PDM_PER_HZ         0.75f
#define M17_OUTER_DEV_HZ       2400.0f  // spec value; see the deviation note above
// The SA818 passes TX audio only 0.55-0.9 s after PTT and fades it in (AFSK needed 1.25 s of flags), so the
// preamble covers that. Payloads the host sends meanwhile are queued, like held-back voice audio: no words
// are lost, at the cost of ~1.3 s latency. The spec's minimum preamble is 40 ms.
#define M17_PREAMBLE_FRAMES    32       // 1.28 s
#define M17_QUEUE_FRAMES       64       // 2.56 s of payloads
#define M17_MAX_CALLSIGN       9

// Codec2 3200 encoding of silence (as used by MMDVMHost and M17 reflectors), sent when the host is late.
static const uint8_t M17_C2_3200_SILENCE[8] = {0x01, 0x00, 0x09, 0x43, 0x9C, 0xE4, 0x21, 0x08};

/**
 * 4FSK symbols (+-1, +-3) at 4800 Bd -> 16 kHz PCM. The RRC filter (alpha 0.5, 8 symbol span, 81 taps at
 * 48 kHz) runs on a virtual 48 kHz grid where symbol k is an impulse at sample 10k, and only every 3rd
 * output is computed: at most 9 taps per output sample. The signal is bandlimited to 3.6 kHz, so the
 * 16 kHz output needs no further filtering. A 40 ms frame (192 symbols) yields exactly 640 samples.
 */
class M17Modulator {
public:
  // pdmPerUnit: output level for a long run of symbols with value 1 (so +3 gives 3 * pdmPerUnit).
  void begin(float pdmPerUnit) {
    float sum = 0;
    for (int i = 0; i < M17_RRC_TAPS; i++) sum += rrc_taps_10[i];
    gain     = pdmPerUnit * M17_SPS48 / sum;  // DC gain of each polyphase branch is ~sum / 10
    symCount = 0;
    outCount = 0;
    memset(hist, 0, sizeof(hist));
  }

  // Appends n symbols and writes the output samples they complete. Returns the number written
  // (n * 10 / 3 on average; exactly 640 for a 192-symbol frame).
  size_t push(const int8_t *sym, size_t n, int16_t *out) {
    size_t w = 0;
    for (size_t i = 0; i < n; i++) {
      uint32_t k        = symCount++;
      hist[k & HIST_MASK] = sym[i];
      // Output m sits at grid index 3m; emit every m that falls into this symbol's slot 10k .. 10k+9.
      while (M17_DECIM * outCount <= M17_SPS48 * k + (M17_SPS48 - 1)) {
        uint32_t n48 = M17_DECIM * outCount++;
        float acc    = 0;
        // y[n] = sum_j s[j] * h[n - 10 j] over 0 <= n - 10 j <= 80; here n / 10 == k.
        for (int32_t j = (int32_t)k; j >= 0 && n48 - M17_SPS48 * (uint32_t)j < M17_RRC_TAPS; j--) {
          acc += hist[j & HIST_MASK] * rrc_taps_10[n48 - M17_SPS48 * j];
        }
        float v  = acc * gain;
        out[w++] = (int16_t)constrain(v, -32767.0f, 32767.0f);
      }
    }
    return w;
  }

private:
  static const uint32_t HIST_MASK = 15;  // the filter spans 9 symbols
  int8_t hist[HIST_MASK + 1];
  uint32_t symCount = 0, outCount = 0;
  float gain = 0;
};

/**
 * Pre-equaliser for the SA818's low-frequency roll-off (design, measurements and derivation:
 * tools/hwtest/m17_eq_design.py, tools/hwtest/tx_lowfreq.py).
 *
 * The SA818 TX audio path is a 4th-order high-pass at ~30 Hz even with SETFILTER all off. 4FSK has energy
 * down to DC, and the high-pass's phase error reaches several hundred Hz: without this the eye on air was
 * closed (raw BER 11%, LSF CRC failing). The SA818 only clips after its high-pass (a 25 Hz tone stays linear
 * at 3x the in-band clip level), so the low frequencies can be boosted before it.
 *
 * The equaliser is the regularised zero-phase inverse conj(H) / (|H|^2 + 0.01): overall response |H|^2 /
 * (|H|^2 + 0.01), a zero-phase high-pass at ~20 Hz. It factors into a causal part (two biquads) and an
 * anti-causal high-pass (two biquads) that runs backwards in time over the current frame plus
 * M17_EQ_LOOKAHEAD frames of look-ahead. Cost: ~1.3 MFLOP/s, 80 ms of extra delay, peaks before the SA818 at
 * ~2.9x the outer symbol level (on air ~1.44x, same as without the roll-off).
 */
struct M17Biquad {
  float b0, b1, b2, a1, a2;
};
static const M17Biquad M17_EQ_CAUSAL[2] = {
    {1.015943133e+00f, -2.000892340e+00f, 9.851013284e-01f, -1.988046803e+00f, 9.880842341e-01f},
    {1.000000000e+00f, -1.978677501e+00f, 9.788351077e-01f, -1.991760444e+00f, 9.918241836e-01f},
};
static const M17Biquad M17_EQ_REVERSE[2] = {
    {9.899543668e-01f, -1.979908734e+00f, 9.899543668e-01f, -1.988046803e+00f, 9.880842341e-01f},
    {1.000000000e+00f, -2.000000000e+00f, 1.000000000e+00f, -1.991760444e+00f, 9.918241836e-01f},
};
#define M17_EQ_LOOKAHEAD 2  // frames; the anti-causal part's warm-up error is negligible after 80 ms

class M17Equalizer {
public:
  void reset() {
    first = held = 0;
    memset(zc, 0, sizeof(zc));
  }

  // Takes one frame of M17_SAMPLES_PER_FRAME samples. Once M17_EQ_LOOKAHEAD frames of look-ahead are
  // buffered, writes the equalised frame that many frames older to out and returns true.
  bool push(const int16_t *in, int16_t *out) {
    memcpy(ring[(first + held) % N], in, sizeof(ring[0]));
    if (++held < N) return false;
    float z[2][2] = {};
    for (int f = N - 1; f >= 0; f--) {  // anti-causal part: backwards from the newest sample, zero state
      const int16_t *x = ring[(first + f) % N];
      for (int i = M17_SAMPLES_PER_FRAME - 1; i >= 0; i--) {
        float v = run(M17_EQ_REVERSE, z, x[i]);
        if (f == 0) tmp[i] = v;
      }
    }
    for (int i = 0; i < M17_SAMPLES_PER_FRAME; i++) {
      float v = run(M17_EQ_CAUSAL, zc, tmp[i]);  // not inside constrain(): it is a macro
      out[i]  = (int16_t)constrain(v, -32767.0f, 32767.0f);
    }
    first = (first + 1) % N;
    held--;
    return true;
  }

private:
  static const int N = M17_EQ_LOOKAHEAD + 1;

  // Two biquads in cascade, transposed direct form II.
  static inline float run(const M17Biquad *s, float z[2][2], float x) {
    for (int k = 0; k < 2; k++) {
      float y  = s[k].b0 * x + z[k][0];
      z[k][0] = s[k].b1 * x - s[k].a1 * y + z[k][1];
      z[k][1] = s[k].b2 * x - s[k].a2 * y;
      x        = y;
    }
    return x;
  }

  int16_t ring[N][M17_SAMPLES_PER_FRAME];
  float tmp[M17_SAMPLES_PER_FRAME];
  float zc[2][2];
  uint8_t first = 0, held = 0;
};

enum M17TxState { M17_IDLE, M17_PREAMBLE, M17_LSF, M17_STREAM, M17_EOT, M17_FINISH, M17_TONE };

static M17TxState m17State = M17_IDLE;
static M17Modulator m17Mod;
static lsf_t m17Lsf;
static uint8_t m17Queue[M17_QUEUE_FRAMES][M17_PAYLOAD_BYTES];
static uint8_t m17QHead = 0, m17QCount = 0;
static bool m17EndRequested = false;
static uint16_t m17PreambleSent = 0, m17FrameNumber = 0, m17Frames = 0, m17Underruns = 0, m17Dropped = 0;
static uint8_t m17LichCnt = 0;
static Mode m17ReturnMode = MODE_RX;
static int16_t m17Pcm[M17_SAMPLES_PER_FRAME + 32];
static M17Equalizer m17Eq;
static int16_t m17EqOut[M17_SAMPLES_PER_FRAME];
static bool m17EqActive = false;           // this transmission goes through m17Eq
float m17OuterDevHz = M17_OUTER_DEV_HZ;  // adjustable in debug builds (COMMAND_HOST_DEBUG_M17)
bool m17EqEnabled   = true;              // can be switched off in debug builds (COMMAND_HOST_DEBUG_M17)

inline bool m17TxActive() {
  return m17State != M17_IDLE;
}

// Copies a NUL-padded callsign field into a C string; false if empty or too long.
static bool m17Callsign(char out[M17_MAX_CALLSIGN + 1], const char *field, size_t fieldLen) {
  size_t n = strnlen(field, fieldLen);
  if (n == 0 || n > M17_MAX_CALLSIGN) return false;
  memcpy(out, field, n);
  out[n] = 0;
  return true;
}

/**
 * COMMAND_HOST_M17_START: build the LSF and key up. Returns false (and the caller reports it) if the
 * parameters are invalid or the radio is already transmitting.
 */
bool m17TxStart(const M17Start &start) {
  char src[M17_MAX_CALLSIGN + 1], dst[M17_MAX_CALLSIGN + 1];
  if (m17TxActive() || mode == MODE_TX) {
    _LOGE("M17 start rejected: already transmitting");
    return false;
  }
  if (!m17Callsign(src, start.src, sizeof(start.src)) || !m17Callsign(dst, start.dst, sizeof(start.dst)) || start.can > 15) {
    _LOGE("M17 start rejected: bad callsign or CAN");
    return false;
  }
  uint16_t type = M17_TYPE_STREAM | M17_TYPE_VOICE | M17_TYPE_ENCR_NONE | M17_TYPE_CAN(start.can);
  if (set_LSF(&m17Lsf, src, dst, type, NULL) != 0) {
    _LOGE("M17 start rejected: callsign encoding failed");
    return false;
  }
  m17QHead = m17QCount = 0;
  m17EndRequested      = false;
  m17PreambleSent = m17FrameNumber = m17Frames = m17Underruns = m17Dropped = 0;
  m17LichCnt                                                      = 0;
  m17Mod.begin(m17OuterDevHz / 3.0f * M17_PDM_PER_HZ);
  m17Eq.reset();
  m17EqActive   = m17EqEnabled;
  m17ReturnMode = (mode == MODE_STOPPED) ? MODE_STOPPED : MODE_RX;
  setMode(MODE_TX);  // starts the I2S output and keys PTT
  txExternalSource = true;
  m17State         = M17_PREAMBLE;
  _LOGI("M17 TX %s -> %s, CAN %u, outer deviation %.0f Hz, equaliser %s", src, dst, start.can, m17OuterDevHz,
        m17EqActive ? "on" : "off");
  return true;
}

// COMMAND_HOST_M17_VOICE: n * 16 bytes of stream payload.
void m17TxVoice(const uint8_t *data, size_t len) {
  if (!m17TxActive() || m17EndRequested || m17State >= M17_EOT) return;
  for (size_t off = 0; off + M17_PAYLOAD_BYTES <= len; off += M17_PAYLOAD_BYTES) {
    if (m17QCount == M17_QUEUE_FRAMES) {  // host far ahead: drop the oldest to bound latency
      m17QHead = (m17QHead + 1) % M17_QUEUE_FRAMES;
      m17QCount--;
      m17Dropped++;
    }
    memcpy(m17Queue[(m17QHead + m17QCount) % M17_QUEUE_FRAMES], data + off, M17_PAYLOAD_BYTES);
    m17QCount++;
  }
}

// COMMAND_HOST_M17_END: the queued payloads are still sent; the last one carries the EOS bit.
void m17TxEnd() {
  if (m17TxActive()) m17EndRequested = true;
}

#ifndef RELEASE
// COMMAND_HOST_DEBUG_TONE: up to two sine tones (amplitudes in Hz of wide-mode deviation) straight into the
// PDM output, bypassing Opus, for measuring the SA818's TX audio path (frequency response, clip point).
static float m17ToneF[2], m17ToneA[2], m17TonePh[2];
static uint32_t m17ToneLeft = 0;

bool m17ToneStart(const DebugTone &t) {
  if (m17TxActive() || mode == MODE_TX) return false;
  m17ToneF[0] = t.f1;
  m17ToneF[1] = t.f2;
  m17ToneA[0] = constrain(t.a1, 0.0f, 20000.0f) * M17_PDM_PER_HZ;
  m17ToneA[1] = constrain(t.a2, 0.0f, 20000.0f) * M17_PDM_PER_HZ;
  m17TonePh[0] = m17TonePh[1] = 0;
  m17ToneLeft  = (uint32_t)(constrain(t.seconds, 0.1f, 20.0f) * AUDIO_SAMPLE_RATE);
  m17Frames = m17Underruns = m17Dropped = 0;
  m17Mod.begin(0.0f);   // the FINISH step rings the modulator out: silent here
  m17EqActive = false;  // tones measure the raw path
  m17ReturnMode = (mode == MODE_STOPPED) ? MODE_STOPPED : MODE_RX;
  setMode(MODE_TX);
  txExternalSource = true;
  m17State         = M17_TONE;
  _LOGI("debug tone %.1f Hz / %.0f Hz dev + %.1f Hz / %.0f Hz dev, %.1f s", t.f1, t.a1, t.f2, t.a2, t.seconds);
  return true;
}

static void m17ToneFrame() {
  for (int i = 0; i < M17_SAMPLES_PER_FRAME; i++) {
    float v = 0;
    for (int k = 0; k < 2; k++) {
      v += m17ToneA[k] * sinf(m17TonePh[k]);
      m17TonePh[k] += 2.0f * (float)M_PI * m17ToneF[k] / AUDIO_SAMPLE_RATE;
      if (m17TonePh[k] > (float)M_PI) m17TonePh[k] -= 2.0f * (float)M_PI;
    }
    m17Pcm[i] = (int16_t)constrain(v, -32767.0f, 32767.0f);
  }
  m17ToneLeft = m17ToneLeft > M17_SAMPLES_PER_FRAME ? m17ToneLeft - M17_SAMPLES_PER_FRAME : 0;
  if (m17ToneLeft == 0) m17State = M17_FINISH;
  txSetPending(m17Pcm, M17_SAMPLES_PER_FRAME);
}
#endif

// Generates the next 40 ms frame and hands it to the TX output (non-blocking).
static void m17NextFrame() {
  int8_t sym[SYM_PER_FRA];
  uint32_t n = 0;
  switch (m17State) {
#ifndef RELEASE
    case M17_TONE:
      m17ToneFrame();
      return;
#endif
    case M17_PREAMBLE:
      gen_preamble_i8(sym, &n, PREAM_LSF);
      if (++m17PreambleSent >= M17_PREAMBLE_FRAMES) m17State = M17_LSF;
      break;
    case M17_LSF:
      gen_frame_i8(sym, NULL, FRAME_LSF, &m17Lsf, 0, 0);
      m17State = M17_STREAM;
      break;
    case M17_STREAM: {
      uint8_t payload[M17_PAYLOAD_BYTES];
      bool last;
      if (m17QCount > 0) {
        memcpy(payload, m17Queue[m17QHead], M17_PAYLOAD_BYTES);
        m17QHead = (m17QHead + 1) % M17_QUEUE_FRAMES;
        m17QCount--;
        last = m17EndRequested && m17QCount == 0;
      } else {
        memcpy(payload, M17_C2_3200_SILENCE, 8);
        memcpy(payload + 8, M17_C2_3200_SILENCE, 8);
        last = m17EndRequested;
        if (!last) m17Underruns++;
      }
      uint16_t fn = m17FrameNumber | (last ? 0x8000 : 0);
      gen_frame_i8(sym, payload, FRAME_STR, &m17Lsf, m17LichCnt, fn);
      m17FrameNumber = (m17FrameNumber + 1) & 0x7FFF;
      m17LichCnt     = (m17LichCnt + 1) % 6;
      m17Frames++;
      if (last) m17State = M17_EOT;
      break;
    }
    case M17_EOT:
      gen_eot_i8(sym, &n);
      m17State = M17_FINISH;
      break;
    default:
      return;
  }
  size_t samples = m17Mod.push(sym, SYM_PER_FRA, m17Pcm);  // always M17_SAMPLES_PER_FRAME
  if (!m17EqActive) {
    txSetPending(m17Pcm, samples);
  } else if (m17Eq.push(m17Pcm, m17EqOut)) {  // nothing yet while the look-ahead fills
    txSetPending(m17EqOut, M17_SAMPLES_PER_FRAME);
  }
}

static void m17Finish(bool ok) {
  txExternalSource = false;
  m17State         = M17_IDLE;
  _LOGI("M17 TX done: %u stream frames, %u underruns, %u dropped", m17Frames, m17Underruns, m17Dropped);
  sendM17TxDone(ok, m17Frames, m17Underruns, m17Dropped);
}

void m17TxLoop() {
  if (!m17TxActive()) return;
  if (mode != MODE_TX) {  // stopped from elsewhere (host gone, STOP)
    m17Finish(false);
    return;
  }
  if (!txStreamConfigured) {  // I2S output failed to start: don't sit keyed with a dead carrier
    setMode(m17ReturnMode);
    m17Finish(false);
    return;
  }
  if (millis() - txStartTime > RUNAWAY_TX_SEC * 1000UL) {
    _LOGE("M17 TX runaway, unkeying");
    setMode(m17ReturnMode);
    m17Finish(false);
    return;
  }
  // Keep the DMA topped up: one frame is generated whenever the previous one has been handed over.
  for (int guard = 0; guard < 3 + M17_EQ_LOOKAHEAD; guard++) {
    if (!txFlushPending(0)) return;  // DMA full
    if (m17State == M17_FINISH) {
      static const int8_t zeros[SYM_PER_FRA] = {0};
      if (m17EqActive) {
        // one frame lets the RRC ring out, then flush the equaliser's look-ahead
        for (int f = 0; f <= M17_EQ_LOOKAHEAD; f++) {
          m17Mod.push(zeros, SYM_PER_FRA, m17Pcm);
          if (m17Eq.push(m17Pcm, m17EqOut)) txWriteBlocking(m17EqOut, M17_SAMPLES_PER_FRAME);
        }
      } else {
        txWriteBlocking(m17Pcm, m17Mod.push(zeros, 8, m17Pcm));  // let the filter ring out
      }
      txDrain();
      setMode(m17ReturnMode);
      m17Finish(true);
      return;
    }
    m17NextFrame();
  }
}
