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
 * TX audio: host sends Opus packets -> jitter buffer -> Opus decode (PLC on gaps) -> limiter ->
 * I2S0 in PDM mode on GPIO25 -> RC filter -> SA818 mic input.
 *
 * The I2S driver is used directly (not via audio-tools) so writes can be non-blocking and so a mono
 * stream is written as whole stereo frames (audio-tools did one blocking i2s_write per sample).
 */

#include <Arduino.h>
#include <driver/i2s.h>
#include <driver/dac.h>
#include <driver/rtc_io.h>
#include <esp_task_wdt.h>
#include "globals.h"
#include "transport.h"
#include "opus_codec.h"

#define TX_I2S_PORT         I2S_NUM_0
#define TX_PIN_PDM_CLK      27
#define TX_DMA_BUF_LEN      320  // samples per DMA buffer (20 ms)
#define TX_DMA_BUF_COUNT    4    // 80 ms of DMA, also absorbs host jitter
#define TX_QUEUE_SLOTS      64   // Opus packets (1.28 s of 20 ms frames)
#define TX_PREBUFFER_MS     60   // audio queued before playout starts
#define TX_PREBUFFER_WAIT_MS 120 // start anyway if the host sends less than the prebuffer
#define TX_MAX_QUEUED_MS    1200 // beyond this, drop old packets to bound latency
// The SA818 passes no TX audio for a while after PTT and then fades it in: usable level was reached
// 0.55-0.9 s after keying in HackRF captures, varying between transmissions (independent of our output,
// which was also tested running well before keying). Audio the host sends meanwhile is held back and
// played once the radio is ready, so the first words are not lost; after PTT is released the queue is
// played out before unkeying.
#define TX_RADIO_READY_MS   950
// The SA818 also delays audio internally; unkeying right after our output finished cut off the last
// tens of ms (the end of APRS frames failed CRC). Keep the carrier up this long after playout.
#define TX_TAIL_MS          120
#define TX_MAX_PLC_FRAMES   3    // conceal up to 60 ms of lost audio, then output silence

// The SA818 mic input clips hard between -24 and -21 dBFS of PDM full scale (3rd harmonic -66 dBc at
// -24 dBFS, -28 dBc at -21 dBFS), regardless of wide/narrow bandwidth (measured with a HackRF). Peaks are
// limited just below that; quieter audio passes unchanged.
#define TX_LIMIT_CEILING    2200  // -23.5 dBFS -> ~2.9 kHz deviation (wide) / ~1.45 kHz (narrow)
#define TX_LIMIT_RELEASE_MS 80

// Tx runaway detection
uint32_t txStartTime = 0;
const uint16_t RUNAWAY_TX_SEC = 200;

bool txStreamConfigured = false;
// Another generator (M17) owns the TX output while keyed; the Opus voice playout stays out of the way.
bool txExternalSource = false;

// Between transmissions GPIO25 is held at mid-rail by DAC1, the same DC level as idle PDM output. The
// audio path to the SA818 is AC-coupled; if the pin floats instead, its coupling capacitor has to charge
// every time PDM starts, which muted the first part of each transmission.
inline void txIdleBiasOn() {
  dac_output_enable(DAC_CHANNEL_1);  // GPIO25
  dac_output_voltage(DAC_CHANNEL_1, 128);
}
inline void txIdleBiasOff() {
  dac_output_disable(DAC_CHANNEL_1);
  rtc_gpio_deinit(GPIO_NUM_25);  // give the pad back to the digital GPIO matrix, or PDM never reaches it
}

// ---- packet queue (filled from the protocol handler, drained by txAudioLoop)
struct TxPacket {
  uint16_t len;
  uint8_t data[OPUS_MAX_PACKET_SIZE];
};
static TxPacket txQueue[TX_QUEUE_SLOTS];
static uint8_t txQHead = 0, txQCount = 0;
static uint32_t txQueuedSamples = 0;  // decoded length of queued packets
static bool txPlaying = false;
static bool txReleaseRequested = false;  // host released PTT: play out what is queued, then unkey
static uint32_t txFirstPacketMs = 0;
static uint8_t txPlcRun = 0;

// ---- playout bookkeeping
static int16_t __attribute__((aligned(4))) txPcm[OPUS_MAX_DECODE_SAMPLES];
static int16_t __attribute__((aligned(4))) txStereo[2 * OPUS_MAX_DECODE_SAMPLES];
static size_t txPendingBytes = 0, txPendingOffset = 0;
// DMA fill tracking: samples written vs. DMA buffers finished (I2S_EVENT_TX_DONE), counted since the
// first write after (re)start. The buffer playing at that moment holds silence, hence the -1 below.
static QueueHandle_t txI2SEvents = nullptr;
static int32_t txWrittenSamples = 0;
static int32_t txDoneBuffers = 0;
static bool txDmaStarted = false;

// ---- statistics (logged at end of each transmission)
struct TxStats {
  uint32_t packets, decoded, plc, silence, dropped, underruns, maxQueue;
} txStats;

// ---- peak limiter (instant attack, exponential release)
static float txLimEnv = 0;
static float txLimRelease = 0;

inline void txLimit(int16_t *pcm, size_t n) {
  for (size_t i = 0; i < n; i++) {
    float a = fabsf((float)pcm[i]);
    txLimEnv = (a > txLimEnv) ? a : txLimEnv * txLimRelease;
    if (txLimEnv > TX_LIMIT_CEILING) {
      pcm[i] = (int16_t)((float)pcm[i] * (TX_LIMIT_CEILING / txLimEnv));
    }
  }
}

static esp_err_t txI2SInstall() {
  i2s_config_t cfg = {};
  cfg.mode                 = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX | I2S_MODE_PDM);
  cfg.sample_rate          = AUDIO_SAMPLE_RATE;
  cfg.bits_per_sample      = I2S_BITS_PER_SAMPLE_16BIT;
  cfg.channel_format       = I2S_CHANNEL_FMT_RIGHT_LEFT;
  cfg.communication_format = I2S_COMM_FORMAT_STAND_I2S;
  cfg.intr_alloc_flags     = 0;
  cfg.dma_buf_count        = TX_DMA_BUF_COUNT;
  cfg.dma_buf_len          = TX_DMA_BUF_LEN;
  cfg.use_apll             = true;
  cfg.tx_desc_auto_clear   = true;  // on underrun output silence, not a replay of the last buffer
  esp_err_t err            = i2s_driver_install(TX_I2S_PORT, &cfg, 32, &txI2SEvents);
  if (err != ESP_OK) return err;
  i2s_pin_config_t pins = {};
  pins.mck_io_num       = I2S_PIN_NO_CHANGE;
  pins.bck_io_num       = I2S_PIN_NO_CHANGE;
  pins.ws_io_num        = TX_PIN_PDM_CLK;
  pins.data_out_num     = hw.pins.pinAudioOut;
  pins.data_in_num      = I2S_PIN_NO_CHANGE;
  txIdleBiasOff();
  err                   = i2s_set_pin(TX_I2S_PORT, &pins);
  i2s_zero_dma_buffer(TX_I2S_PORT);
  return err;
}

static void txResetState() {
  txQHead = txQCount = 0;
  txQueuedSamples    = 0;
  txPlaying          = false;
  txReleaseRequested = false;
  txFirstPacketMs    = 0;
  txPlcRun           = 0;
  txPendingBytes = txPendingOffset = 0;
  txWrittenSamples                 = 0;
  txDoneBuffers                    = 0;
  txDmaStarted                     = false;
  txLimEnv                         = 0;
  memset(&txStats, 0, sizeof(txStats));
}

void initI2STx() {
  txResetState();
  txLimRelease = expf(-1.0f / (AUDIO_SAMPLE_RATE * TX_LIMIT_RELEASE_MS / 1000.0f));
  if (!initOpusDecoder()) {
    DBG("[TX] ERROR: Opus decoder unavailable\n");
    return;
  }
  opus_decoder_ctl(opusDecoder, OPUS_RESET_STATE);
  esp_err_t err = txI2SInstall();
  if (err != ESP_OK) {
    DBG("[TX] I2S install failed: %d\n", err);
    return;
  }
  txStreamConfigured = true;
}

void endI2STx() {
  if (txStreamConfigured) {
    // Hand the pin straight back to the mid-rail DAC bias: if the last PDM bit held the line high or low
    // (or the pin floated), the DC step across the AC-coupling cap would be an audible pop.
    i2s_driver_uninstall(TX_I2S_PORT);
    txIdleBiasOn();
    txI2SEvents = nullptr;
    DBG("[TX] PTT held %lu ms\n", millis() - txStartTime);
    DBG("[TX] pkts %u dec %u plc %u silence %u dropped %u underruns %u maxQ %u\n", txStats.packets, txStats.decoded,
        txStats.plc, txStats.silence, txStats.dropped, txStats.underruns, txStats.maxQueue);
  }
  txStreamConfigured = false;
}

static void txPollDmaEvents() {
  i2s_event_t ev;
  while (txI2SEvents && xQueueReceive(txI2SEvents, &ev, 0) == pdTRUE) {
    if (ev.type == I2S_EVENT_TX_DONE && txDmaStarted) txDoneBuffers++;
  }
}

// Samples of real audio still waiting in DMA. Negative means DMA ran dry and played silence.
static inline int32_t txDmaQueuedSamples() {
  txPollDmaEvents();
  if (!txDmaStarted) return 0;
  return txWrittenSamples - max(0, txDoneBuffers - 1) * TX_DMA_BUF_LEN;
}

// Hand the pending stereo buffer to DMA without blocking. Returns true once it is fully written.
static bool txFlushPending(TickType_t wait) {
  while (txPendingOffset < txPendingBytes) {
    size_t written = 0;
    i2s_write(TX_I2S_PORT, (uint8_t *)txStereo + txPendingOffset, txPendingBytes - txPendingOffset, &written, wait);
    txPollDmaEvents();  // keep the event queue from overflowing during long blocking writes (AFSK)
    if (written == 0) return false;
    if (!txDmaStarted) {
      txPollDmaEvents();  // discard events from the silence that played before
      txDmaStarted  = true;
      txDoneBuffers = 0;
    }
    txPendingOffset += written;
    txWrittenSamples += written / (2 * sizeof(int16_t));
  }
  return true;
}

static void txSetPending(const int16_t *mono, size_t n) {
  for (size_t i = 0; i < n; i++) {
    txStereo[2 * i] = txStereo[2 * i + 1] = mono[i];
  }
  txPendingBytes  = n * 2 * sizeof(int16_t);
  txPendingOffset = 0;
}

/**
 * Write mono PCM to the TX output, blocking until it is queued in DMA (used by the AFSK generator).
 */
void txWriteBlocking(const int16_t *mono, size_t n) {
  if (!txStreamConfigured) return;
  while (n > 0) {
    size_t chunk = min(n, (size_t)OPUS_MAX_DECODE_SAMPLES);
    txSetPending(mono, chunk);
    while (!txFlushPending(pdMS_TO_TICKS(50))) {
      esp_task_wdt_reset();
    }
    mono += chunk;
    n -= chunk;
  }
}

// Block until everything written so far has been played out (plus the radio's own audio latency).
void txDrain() {
  if (!txStreamConfigured) return;
  uint32_t start = millis();
  while (txDmaQueuedSamples() > 0 && millis() - start < 2000) {
    delay(5);
  }
  delay(TX_TAIL_MS);
}

// Host released PTT. Unkeying happens in txAudioLoop once queued audio has been played.
void txRequestRelease() {
  txReleaseRequested = true;
}

// Host pressed PTT again while we were still playing out the previous transmission.
void txCancelRelease() {
  txReleaseRequested = false;
}

// Queue an Opus packet from the host. Called from the protocol handler.
void processTxAudio(const uint8_t *opusData, size_t opusLen) {
  if (!txStreamConfigured || txReleaseRequested || opusLen == 0 || opusLen > OPUS_MAX_PACKET_SIZE) return;
  int samples = opus_packet_get_nb_samples(opusData, opusLen, AUDIO_SAMPLE_RATE);
  if (samples <= 0 || samples > OPUS_MAX_DECODE_SAMPLES) return;
  txStats.packets++;
  // Bound latency: if the host got far ahead, drop the oldest packets.
  while (txQCount == TX_QUEUE_SLOTS || (txQCount > 0 && txQueuedSamples + samples > TX_MAX_QUEUED_MS * AUDIO_SAMPLE_RATE / 1000)) {
    TxPacket &old = txQueue[txQHead];
    txQueuedSamples -= opus_packet_get_nb_samples(old.data, old.len, AUDIO_SAMPLE_RATE);
    txQHead = (txQHead + 1) % TX_QUEUE_SLOTS;
    txQCount--;
    txStats.dropped++;
  }
  TxPacket &p = txQueue[(txQHead + txQCount) % TX_QUEUE_SLOTS];
  p.len       = opusLen;
  memcpy(p.data, opusData, opusLen);
  txQCount++;
  txQueuedSamples += samples;
  if (txQCount > txStats.maxQueue) txStats.maxQueue = txQCount;
  if (txFirstPacketMs == 0) txFirstPacketMs = millis();
}

void txAudioLoop() {
  if (mode != MODE_TX || txExternalSource) return;
  if ((millis() - txStartTime) > RUNAWAY_TX_SEC * 1000UL) {  // runaway tx
    setMode(MODE_RX);
    return;
  }
  if (!txStreamConfigured) return;

  // Released and everything played: unkey.
  if (txReleaseRequested && txQCount == 0 && txPendingOffset >= txPendingBytes &&
      (!txPlaying || txPlcRun > 0 || txQueuedSamples == 0)) {
    txDrain();
    setMode(MODE_RX);
    return;
  }

  if (!txPlaying) {
    if (millis() - txStartTime < TX_RADIO_READY_MS) return;  // radio not passing audio yet
    bool enough   = txQueuedSamples >= TX_PREBUFFER_MS * AUDIO_SAMPLE_RATE / 1000;
    bool waited   = txFirstPacketMs != 0 && millis() - txFirstPacketMs > TX_PREBUFFER_WAIT_MS;
    if (!enough && !waited && !txReleaseRequested) return;
    if (txQCount == 0) return;
    txPlaying = true;
    DBG("[TX] playout starts %lu ms after PTT, %u packets queued\n", millis() - txStartTime, txQCount);
  }

  // Keep DMA topped up: decode the next packet whenever the previous one has been handed over.
  for (int guard = 0; guard < 4; guard++) {
    if (!txFlushPending(0)) return;  // DMA full
    int32_t queued = txDmaQueuedSamples();
    if (queued < 0) {  // DMA ran dry (host stalled): restart the bookkeeping
      txStats.underruns++;
      txWrittenSamples = 0;
      txDoneBuffers    = 0;
      txDmaStarted     = false;
      queued           = 0;
    }
    int n;
    if (txQCount > 0) {
      TxPacket &p = txQueue[txQHead];
      n           = opus_decode(opusDecoder, p.data, p.len, txPcm, OPUS_MAX_DECODE_SAMPLES, 0);
      txQueuedSamples -= opus_packet_get_nb_samples(p.data, p.len, AUDIO_SAMPLE_RATE);
      txQHead = (txQHead + 1) % TX_QUEUE_SLOTS;
      txQCount--;
      txPlcRun = 0;
      txStats.decoded++;
    } else if (txReleaseRequested) {
      return;  // nothing left to play; the release check above unkeys once DMA is drained
    } else if (queued > TX_DMA_BUF_LEN) {
      return;  // nothing new yet, but DMA still has > 20 ms to play: wait for the host
    } else if (txPlcRun < TX_MAX_PLC_FRAMES) {
      n = opus_decode(opusDecoder, nullptr, 0, txPcm, OPUS_FRAME_SIZE, 0);  // packet loss concealment
      txPlcRun++;
      txStats.plc++;
    } else {
      memset(txPcm, 0, OPUS_FRAME_SIZE * sizeof(int16_t));
      n = OPUS_FRAME_SIZE;
      txStats.silence++;
    }
    if (n <= 0) continue;
    txLimit(txPcm, n);
    txSetPending(txPcm, n);
  }
}
