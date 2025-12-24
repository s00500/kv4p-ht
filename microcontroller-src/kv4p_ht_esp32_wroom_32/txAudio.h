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
#include <esp_task_wdt.h>
#include "globals.h"
#include "protocol.h"
#include "opus_codec.h"

// TX audio state
bool txStreamConfigured = false;
I2SStream i2sOutput;
AudioInfo txInfo(AUDIO_SAMPLE_RATE, 1, 16);

// Tx runaway detection stuff
uint32_t txStartTime = -1;
const uint16_t RUNAWAY_TX_SEC = 200;

// Aligned PCM buffer for decoded audio
static int16_t __attribute__((aligned(4))) txPcmBuffer[OPUS_FRAME_SIZE];

// Frame counter for debug logging
static uint32_t txFrameCount = 0;

void initI2STx() {
  txFrameCount = 0;  // Reset frame counter for new TX session
  Serial.printf("[TX] initI2STx starting, free heap: %d\n", ESP.getFreeHeap());

  // Initialize Opus decoder if not already done
  if (!initOpusDecoder()) {
    Serial.println("[TX] ERROR: Failed to initialize Opus decoder");
    return;
  }

  // Configure I2S output for PDM
  auto config = i2sOutput.defaultConfig(TX_MODE);
  config.copyFrom(txInfo);
  config.pin_data = hw.pins.pinAudioOut;
  config.pin_ws = 27;
  config.use_apll = true;
  config.auto_clear = false;
  config.signal_type = PDM;

  i2sOutput.begin(config);
  Serial.println("[TX] I2S output started");

  i2s_zero_dma_buffer(I2S_NUM_0);
  txStreamConfigured = true;

  Serial.printf("[TX] initI2STx complete, free heap: %d\n", ESP.getFreeHeap());
}

void endI2STx() {
  if (txStreamConfigured) {
    Serial.println("[TX] Pausing TX audio...");
    // Set pin to INPUT before stopping I2S to avoid end-of-TX click
    pinMode(hw.pins.pinAudioOut, INPUT);
    i2sOutput.end();
    Serial.printf("[TX] TX audio paused, free heap: %d\n", ESP.getFreeHeap());
  }
  // Note: Keep decoder alive to avoid heap fragmentation
}

// Process incoming Opus audio data from BLE
void processTxAudio(uint8_t *opusData, size_t opusLen) {
  if (!txStreamConfigured) {
    Serial.printf("[TX] Not configured, dropping frame (opusLen=%d)\n", opusLen);
    return;
  }

  // Decode Opus to PCM
  int decodedSamples = decodeOpusFrame(opusData, opusLen, txPcmBuffer, OPUS_FRAME_SIZE);

  txFrameCount++;
  // Log first 5, frames 50-70 (where AFSK should be after 55-frame preamble), and every 50th
  if (txFrameCount <= 5 || (txFrameCount >= 50 && txFrameCount <= 70) || txFrameCount % 50 == 0) {
    int16_t maxAmp = 0;
    for (int i = 0; i < min(decodedSamples, 320); i++) {
      if (abs(txPcmBuffer[i]) > maxAmp) maxAmp = abs(txPcmBuffer[i]);
    }
    Serial.printf("[TX] Frame %d: opus=%d bytes, decoded=%d samples, maxAmp=%d\n",
                  txFrameCount, opusLen, decodedSamples, maxAmp);
  }

  if (decodedSamples > 0) {
    // Write PCM to I2S output
    size_t bytesToWrite = decodedSamples * sizeof(int16_t);
    size_t bytesWritten = 0;

    while (bytesWritten < bytesToWrite) {
      size_t written = i2sOutput.write((uint8_t*)(txPcmBuffer) + bytesWritten, bytesToWrite - bytesWritten);
      bytesWritten += written;
      esp_task_wdt_reset();
    }
  }

  esp_task_wdt_reset();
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
