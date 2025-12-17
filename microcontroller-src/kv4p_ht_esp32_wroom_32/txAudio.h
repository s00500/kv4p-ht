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

#include <Arduino.h>
#include <AudioTools.h>
#include <AudioTools/AudioCodecs/CodecOpus.h>
#include <esp_task_wdt.h>
#include "globals.h"
#include "protocol.h"

// Original architecture with EncodedAudioStream
bool txStreamConfigured = false;
I2SStream out;
AudioInfo txInfo(AUDIO_SAMPLE_RATE, 1, 16);
OpusAudioDecoder txDec;
EncodedAudioStream txOut(&out, &txDec);

// Tx runaway detection stuff
uint32_t txStartTime = -1;
const uint16_t RUNAWAY_TX_SEC = 200;

// No-op for compatibility - codec init happens in initI2STx
void initTxCodec() {
  // Intentionally empty - using original init pattern in initI2STx
  Serial.printf("[TX] initTxCodec called (no-op), free heap: %d\n", ESP.getFreeHeap());
}

void initI2STx() {
  Serial.printf("[TX] initI2STx starting, free heap: %d\n", ESP.getFreeHeap());

  auto config = out.defaultConfig(TX_MODE);
  config.copyFrom(txInfo);
  config.pin_data = hw.pins.pinAudioOut;
  config.pin_ws = 27;
  config.use_apll = true;
  config.auto_clear = false;
  config.signal_type = PDM;
  out.begin(config);
  Serial.println("[TX] I2S output started");

  // Configure decoder (but don't begin - let EncodedAudioStream handle that)
  Serial.printf("[TX] Configuring decoder, free heap: %d\n", ESP.getFreeHeap());
  txDec.setAudioInfo(txInfo);
  auto &decoderConfig = txDec.config();
  decoderConfig.max_buffer_write_size = PROTO_MTU;
  Serial.printf("[TX] Decoder configured, free heap: %d\n", ESP.getFreeHeap());

  // Open encoded input stream
  Serial.println("[TX] Starting encoded input stream...");
  txOut.begin(txInfo);

  i2s_zero_dma_buffer(I2S_NUM_0);
  Serial.printf("[TX] initI2STx complete, free heap: %d\n", ESP.getFreeHeap());
  txStreamConfigured = true;
}

void endI2STx() {
  if (txStreamConfigured) {
    Serial.println("[TX] Ending TX audio streams...");
    // Set pin to INPUT before stopping I2S to avoid end-of-TX click.
    pinMode(hw.pins.pinAudioOut, INPUT);
    txOut.end();
    txDec.end();  // Explicitly end decoder to reset state
    out.end();
    Serial.printf("[TX] TX audio ended, free heap: %d\n", ESP.getFreeHeap());
  }
  txStreamConfigured = false;
}

void processTxAudio(uint8_t *src, size_t len) {
  if (!txStreamConfigured) return;

  size_t totalWritten = 0;
  while (totalWritten < len) {
    size_t written = txOut.write(src + totalWritten, len - totalWritten);
    totalWritten += written;
    esp_task_wdt_reset();
  }
}

void inline txAudioLoop() {
  if (mode == MODE_TX) {
    // Check for runaway tx
    if ((millis() - txStartTime) > RUNAWAY_TX_SEC * 1000) {
      setMode(MODE_RX);
      esp_task_wdt_reset();
    }
  }
}
