/*
KV4P-HT (see http://kv4p.com)
Copyright (C) 2025 Vance Vagell

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/
#pragma once

/*
 * RX audio: SA818 audio out -> ADC1 (GPIO34) sampled by I2S0 in ADC mode at 128 kHz -> decimate 8:1 to
 * 16 kHz -> DC removal, gain, squelch mute -> Opus (20 ms frames) -> host.
 *
 * Why oversample: at 16 kHz the ESP32 I2S-ADC's fractional clock divider drops/duplicates a sample every
 * ~260 samples. That is a phase sawtooth on everything received (61 Hz sidebands at -17 dB on a tone,
 * ~12 dB SINAD) and it also smears AFSK bit timing. Measured on hardware (raw ADC captures, HackRF tone):
 *   request 16125 Hz: ~50 us pk timing jitter, 12 dB SINAD
 *   request 64500 Hz: ~16 us,                  23 dB
 *   request 129093 Hz: ~8 us,                  27 dB
 */

#include <Arduino.h>
#include <AudioTools.h>
#include <driver/dac.h>
#include <esp_task_wdt.h>
#include "globals.h"
#include "protocol.h"
#include "opus_codec.h"
#include "debug.h"
#include "transport.h"

#define RX_DECIMATION    8   // 128 kHz -> 16 kHz, in two stages (4, then 2)
// Rate requested from the I2S ADC driver. The real rate is ~0.85% lower than requested; this value was
// calibrated on hardware (pitch of a known received tone) so the real rate is 8 x 16000 Hz. A mismatch
// makes the host receive more or fewer than 50 frames/s, which shows up as slowly growing latency or
// periodic dropouts in the phone's playback buffer.
#ifndef RX_ADC_RATE_REQUEST
#define RX_ADC_RATE_REQUEST 129000
#endif
#define RX_ADC_READ_SAMPLES 512  // raw samples per read (4 ms)
#define RX_ADC_DMA_BUFS     8    // 8 x 512 raw samples = 32 ms of slack (the loop's worst gap is ~15 ms)
#define DECAY_TIME 0.25          // DC remover time constant, seconds

// Decimation filters.
// Generated with scipy.signal.firwin: A = firwin(28, 13000, fs=128000, kaiser 7); B = firwin(43, 6400, fs=32000, kaiser 7)
static const float RX_DECIM_A[28] = {
  +0.000101293f, +0.000551195f, +0.001213274f, +0.001166459f, -0.001158398f, -0.006791754f,
  -0.014332098f, -0.018668778f, -0.011899807f, +0.013037340f, +0.057471806f, +0.113806755f,
  +0.166683660f, +0.198819055f, +0.198819055f, +0.166683660f, +0.113806755f, +0.057471806f,
  +0.013037340f, -0.011899807f, -0.018668778f, -0.014332098f, -0.006791754f, -0.001158398f,
  +0.001166459f, +0.001213274f, +0.000551195f, +0.000101293f
};
static const float RX_DECIM_B[43] = {
  +0.000085511f, -0.000000000f, -0.000454413f, -0.000497294f, +0.000811265f, +0.002021306f,
  -0.000000000f, -0.004245566f, -0.003636585f, +0.004928106f, +0.010610246f, -0.000000000f,
  -0.018052336f, -0.014373256f, +0.018470875f, +0.038535214f, -0.000000000f, -0.067228239f,
  -0.058361893f, +0.090840594f, +0.300533486f, +0.400025956f, +0.300533486f, +0.090840594f,
  -0.058361893f, -0.067228239f, -0.000000000f, +0.038535214f, +0.018470875f, -0.014373256f,
  -0.018052336f, -0.000000000f, +0.010610246f, +0.004928106f, -0.003636585f, -0.004245566f,
  -0.000000000f, +0.002021306f, +0.000811265f, -0.000497294f, -0.000454413f, -0.000000000f,
  +0.000085511f
};


// DC offset remover effect
class DCOffsetRemover {
public:
  DCOffsetRemover(float decay_time = 0.25f, float sample_rate = AUDIO_SAMPLE_RATE): prev_y(0.0f) {
    alpha = 1.0f - expf(-1.0f / (sample_rate * (decay_time / logf(2.0f))));
  }

  float process(float x) {
    prev_y = alpha * x + (1.0f - alpha) * prev_y;
    return x - prev_y;
  }

  void reset(float y) { prev_y = y; }

private:
  float prev_y;
  float alpha;
};

// Streaming FIR decimator: push input samples, get an output every `factor` inputs.
template <size_t TAPS>
class FirDecimator {
public:
  FirDecimator(const float *coeffs, int factor) : h(coeffs), factor(factor) {}
  void reset() { memset(buf, 0, sizeof(buf)); pos = 0; phase = 0; }
  // Returns true and sets out when an output sample is ready.
  inline bool push(float x, float &out) {
    buf[pos] = buf[pos + TAPS] = x;  // doubled buffer: the taps are always contiguous
    pos = (pos + 1) % TAPS;
    if (++phase < factor) return false;
    phase = 0;
    const float *p = &buf[pos];  // oldest sample first
    float acc = 0;
    for (size_t i = 0; i < TAPS; i++) acc += h[i] * p[i];
    out = acc;
    return true;
  }
private:
  const float *h;
  int factor;
  float buf[2 * TAPS] = {};
  size_t pos = 0;
  int phase = 0;
};

// RX audio state
bool rxStreamConfigured = false;
AnalogAudioStream adcInput;
static uint32_t rxAdcRateRequest = RX_ADC_RATE_REQUEST;
static bool rxAdcApll = true;

// Audio processing
DCOffsetRemover dcOffsetRemover(DECAY_TIME, AUDIO_SAMPLE_RATE);
FirDecimator<28> rxDecimA(RX_DECIM_A, 4);
FirDecimator<43> rxDecimB(RX_DECIM_B, 2);
float rxGain = 16.0f;  // 12-bit ADC -> 16-bit PCM
bool rxMuted = false;

static int16_t __attribute__((aligned(4))) rxPcmBuffer[OPUS_FRAME_SIZE];
static size_t rxPcmBufferIndex = 0;

// Diagnostics (reported by statsLoop in debug builds)
uint32_t rxFramesSent = 0;
uint64_t rxRawSamples = 0;
int64_t rxStartUs = 0;
int64_t rxMaxReadGapUs = 0, rxMaxReadUs = 0;
uint32_t rxLongGaps = 0;
int64_t rxReadWaitUs = 0, rxEncodeUs = 0;

// Opus encoding takes ~2/3 of a CPU core, which left the main loop too little headroom: the ADC DMA
// overflowed whenever BLE added work, losing ~8% of the received audio. Encoding therefore runs in its
// own task on core 0 (otherwise used only by the Bluetooth stack). PCM frames go in, Opus packets come
// back; sending stays on the loop task so the transports remain single-threaded.
#define RX_ENC_QUEUE_FRAMES 6  // 120 ms
struct RxOpusPacket {
  uint16_t len;
  uint8_t data[OPUS_MAX_PACKET_SIZE];
};
static QueueHandle_t rxPcmQueue = nullptr;   // int16_t[OPUS_FRAME_SIZE] items
static QueueHandle_t rxOpusQueue = nullptr;  // RxOpusPacket items
static volatile bool rxEncoderFlush = false;
uint32_t rxEncoderDrops = 0;

static void rxEncoderTask(void *) {
  static int16_t pcm[OPUS_FRAME_SIZE];
  static RxOpusPacket pkt;
  while (true) {
    if (xQueueReceive(rxPcmQueue, pcm, portMAX_DELAY) != pdTRUE) continue;
    int64_t e0 = esp_timer_get_time();
    int n = encodeOpusFrame(pcm, OPUS_FRAME_SIZE, pkt.data, OPUS_MAX_PACKET_SIZE);
    rxEncodeUs += esp_timer_get_time() - e0;
    if (n > 0 && !rxEncoderFlush) {
      pkt.len = n;
      if (xQueueSend(rxOpusQueue, &pkt, 0) != pdTRUE) rxEncoderDrops++;
    }
  }
}

static void rxEncoderStart() {
  if (rxPcmQueue) return;
  rxPcmQueue = xQueueCreate(RX_ENC_QUEUE_FRAMES, sizeof(int16_t) * OPUS_FRAME_SIZE);
  rxOpusQueue = xQueueCreate(RX_ENC_QUEUE_FRAMES, sizeof(RxOpusPacket));
  // Opus needs a deep stack (GLOBAL_STACK_SIZE pseudostack is separate). Priority 1: below the BT tasks.
  xTaskCreatePinnedToCore(rxEncoderTask, "rxOpusEnc", 12288, nullptr, 1, nullptr, 0);
}
static int64_t rxLastReadEndUs = 0;
static uint16_t __attribute__((aligned(4))) rxRaw[RX_ADC_READ_SAMPLES];

inline void injectADCBias() {
  dac_output_enable(DAC_CHANNEL_2);  // GPIO26 (DAC1)
  dac_output_voltage(DAC_CHANNEL_2, (255.0 / 3.3) * hw.adcBias);
}

inline void setUpADCAttenuator() {
  adc1_config_channel_atten(I2S_ADC_CHANNEL, hw.adcAttenuation);
}

void initI2SRx() {
  injectADCBias();
  setUpADCAttenuator();
  if (!initOpusEncoder()) {
    DBG("[RX] ERROR: Opus encoder unavailable\n");
    return;
  }
  rxEncoderStart();
  rxEncoderFlush = false;
  auto config = adcInput.defaultConfig(RX_MODE);
  config.sample_rate = rxAdcRateRequest;
  config.channels = 1;
  config.bits_per_sample = 16;
  config.is_auto_center_read = false;  // DC is removed after decimation
  config.use_apll = rxAdcApll;
  config.auto_clear = false;
  config.adc_pin = hw.pins.pinAudioIn;
  config.buffer_size = RX_ADC_READ_SAMPLES;
  config.buffer_count = RX_ADC_DMA_BUFS;
  if (!adcInput.begin(config)) {
    // Typically a DMA buffer allocation failure (fragmented heap). Stay quiet rather than crash.
    _LOGE("RX ADC start failed, largest free DMA block %u", heap_caps_get_largest_free_block(MALLOC_CAP_DMA));
    adcInput.end();
    return;
  }

  rxDecimA.reset();
  rxDecimB.reset();
  dcOffsetRemover.reset(2048.0f);  // mid-scale; avoids a ~0.25 s fade-in at the start of RX
  rxPcmBufferIndex = 0;
  rxRawSamples = 0;
  rxStartUs = esp_timer_get_time();
  rxLastReadEndUs = 0;
  rxMaxReadGapUs = rxMaxReadUs = 0;
  rxLongGaps = 0;
  rxReadWaitUs = rxEncodeUs = 0;
  rxStreamConfigured = true;
}

void endI2SRx() {
  if (rxStreamConfigured) {
    adcInput.end();
    rxPcmBufferIndex = 0;
    // Discard audio still in flight so it is not sent after the mode change.
    rxEncoderFlush = true;
    xQueueReset(rxPcmQueue);
    delay(25);  // let an encode already in progress finish
    xQueueReset(rxOpusQueue);
  }
  rxStreamConfigured = false;
  // Note: Keep encoder alive to avoid heap fragmentation
}

#ifndef RELEASE
// Debug aid: capture raw ADC samples (after the pair-swap fix, before any processing) and send them to
// the host as COMMAND_DEBUG_RAW_ADC frames: [uint32 offset][int16 samples...]. Triggered by
// COMMAND_HOST_DEBUG_CAPTURE(uint16 samples). Lets hardware tests look at the ADC without Opus in between.
static int16_t *rxCapBuf = nullptr;
static size_t rxCapLen = 0, rxCapPos = 0;

void startRxCapture(size_t samples) {
  free(rxCapBuf);
  rxCapBuf = (int16_t *)malloc(samples * sizeof(int16_t));
  rxCapLen = rxCapBuf ? samples : 0;
  rxCapPos = 0;
}

static void rxCaptureSamples(const uint16_t *s, size_t n) {
  if (!rxCapBuf) return;
  for (size_t i = 0; i < n && rxCapPos < rxCapLen; i++) rxCapBuf[rxCapPos++] = s[i];
  if (rxCapPos < rxCapLen) return;
  static uint8_t out[4 + 1000];
  for (size_t off = 0; off < rxCapLen; off += 500) {
    uint32_t o = off;
    size_t n2 = min((size_t)500, rxCapLen - off);
    memcpy(out, &o, 4);
    memcpy(out + 4, rxCapBuf + off, n2 * 2);
    __sendCmdToHost(COMMAND_DEBUG_RAW_ADC, out, 4 + n2 * 2);
    delay(25);  // pace the burst so BLE buffers keep up
    esp_task_wdt_reset();
  }
  free(rxCapBuf);
  rxCapBuf = nullptr;
}
#endif

void rxAudioLoop() {
  if (mode != MODE_RX || !rxStreamConfigured) {
    return;
  }
  rxMuted = squelched;

  int64_t t0 = esp_timer_get_time();
  if (rxLastReadEndUs && t0 - rxLastReadEndUs > rxMaxReadGapUs) rxMaxReadGapUs = t0 - rxLastReadEndUs;
  if (rxLastReadEndUs && t0 - rxLastReadEndUs > 50000) rxLongGaps++;
  size_t bytesRead = adcInput.readBytes((uint8_t *)rxRaw, sizeof(rxRaw));
  rxLastReadEndUs = esp_timer_get_time();
  if (rxLastReadEndUs - t0 > rxMaxReadUs) rxMaxReadUs = rxLastReadEndUs - t0;
  rxReadWaitUs += rxLastReadEndUs - t0;
  size_t n = bytesRead / sizeof(uint16_t);
  rxRawSamples += n;

  // The ESP32 I2S-ADC DMA stores the two 16-bit samples of each 32-bit word in swapped order. Left
  // as-is, every tone f gets a mirror image at fs/2 - f.
  for (size_t i = 0; i + 1 < n; i += 2) {
    uint16_t t = rxRaw[i];
    rxRaw[i] = rxRaw[i + 1];
    rxRaw[i + 1] = t;
  }
#ifndef RELEASE
  rxCaptureSamples(rxRaw, n);
#endif

  for (size_t i = 0; i < n; i++) {
    float a, b;
    if (!rxDecimA.push((float)(rxRaw[i] & 0x0FFF), a)) continue;  // low 12 bits: sample; top 4: channel
    if (!rxDecimB.push(a, b)) continue;
    float y = dcOffsetRemover.process(b) * rxGain;
    if (y > 32767.0f) y = 32767.0f;
    if (y < -32768.0f) y = -32768.0f;
    rxPcmBuffer[rxPcmBufferIndex++] = rxMuted ? 0 : (int16_t)y;
    if (rxPcmBufferIndex == OPUS_FRAME_SIZE) {
      if (xQueueSend(rxPcmQueue, rxPcmBuffer, 0) != pdTRUE) rxEncoderDrops++;
      rxPcmBufferIndex = 0;
    }
  }
  static RxOpusPacket pkt;
  while (xQueueReceive(rxOpusQueue, &pkt, 0) == pdTRUE) {
    sendAudio(pkt.data, pkt.len);
    rxFramesSent++;
  }
  esp_task_wdt_reset();
}
