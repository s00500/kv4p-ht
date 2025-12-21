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
#include <driver/dac.h>
#include <esp_task_wdt.h>
#include "globals.h"
#include "protocol.h"
#include "opus_codec.h"
#include "debug.h"

#define DECAY_TIME 0.25  // seconds

// DC offset remover effect
class DCOffsetRemover {
public:
  DCOffsetRemover(float decay_time = 0.25f, float sample_rate = AUDIO_SAMPLE_RATE): prev_y(0.0f) {
    alpha = 1.0f - expf(-1.0f / (sample_rate * (decay_time / logf(2.0f))));
  }

  int16_t process(int16_t x) {
    prev_y = alpha * x + (1.0f - alpha) * prev_y;
    return x - (int16_t)prev_y;
  }

private:
  float prev_y;
  float alpha;
};

// RX audio state
bool rxStreamConfigured = false;
AnalogAudioStream adcInput;
AudioInfo rxInfo(AUDIO_SAMPLE_RATE, 1, 16);

// Audio processing
DCOffsetRemover dcOffsetRemover(DECAY_TIME, AUDIO_SAMPLE_RATE);
float rxGain = 16.0f;
bool rxMuted = false;

// Aligned PCM buffer for reading from ADC
static int16_t __attribute__((aligned(4))) rxPcmBuffer[OPUS_FRAME_SIZE];
static uint8_t __attribute__((aligned(4))) rxOpusBuffer[OPUS_MAX_PACKET_SIZE];
static size_t rxPcmBufferIndex = 0;

inline void injectADCBias() {
  dac_output_enable(DAC_CHANNEL_2);  // GPIO26 (DAC1)
  dac_output_voltage(DAC_CHANNEL_2, (255.0 / 3.3) * hw.adcBias);
}

inline void setUpADCAttenuator() {
  adc1_config_channel_atten(I2S_ADC_CHANNEL, hw.adcAttenuation);
}

void initI2SRx() {
  Serial.printf("[RX] initI2SRx starting, free heap: %d\n", ESP.getFreeHeap());

  injectADCBias();
  setUpADCAttenuator();
  Serial.println("[RX] ADC configured");

  // Initialize Opus encoder if not already done
  if (!initOpusEncoder()) {
    Serial.println("[RX] ERROR: Failed to initialize Opus encoder");
    return;
  }

  // Start analog input
  auto config = adcInput.defaultConfig(RX_MODE);
  config.copyFrom(rxInfo);
  config.is_auto_center_read = false; // We use dcOffsetRemover instead
  config.use_apll = true;
  config.auto_clear = false;
  config.adc_pin = hw.pins.pinAudioIn;
  config.sample_rate = AUDIO_SAMPLE_RATE * 1.02; // 2% over sample rate to avoid buffer underruns

  Serial.println("[RX] Starting analog input...");
  adcInput.begin(config);

  rxPcmBufferIndex = 0;
  rxStreamConfigured = true;

  Serial.printf("[RX] initI2SRx complete, free heap: %d\n", ESP.getFreeHeap());
}

void endI2SRx() {
  if (rxStreamConfigured) {
    Serial.println("[RX] Pausing RX audio...");
    adcInput.end();
    rxPcmBufferIndex = 0;
    Serial.printf("[RX] RX audio paused, free heap: %d\n", ESP.getFreeHeap());
  }
  // Note: Keep encoder alive to avoid heap fragmentation
}

// Process one sample with effects
inline int16_t processRxSample(int16_t sample) {
  // DC offset removal
  sample = dcOffsetRemover.process(sample);

  // Apply gain
  int32_t amplified = (int32_t)sample * (int32_t)(rxGain);

  // Clamp to int16 range
  if (amplified > 32767) amplified = 32767;
  if (amplified < -32768) amplified = -32768;

  // Apply mute
  if (rxMuted) {
    return 0;
  }

  return (int16_t)amplified;
}

void rxAudioLoop() {
  if (mode != MODE_RX || !rxStreamConfigured) {
    return;
  }

  // Update mute state based on squelch
  rxMuted = squelched;

  // Read available samples from ADC
  // Read up to remaining space in frame buffer
  size_t samplesToRead = OPUS_FRAME_SIZE - rxPcmBufferIndex;
  size_t bytesToRead = samplesToRead * sizeof(int16_t);

  // Temporary buffer for raw ADC data
  int16_t tempBuffer[64];
  size_t chunkSize = min(bytesToRead, sizeof(tempBuffer));

  size_t bytesRead = adcInput.readBytes((uint8_t*)tempBuffer, chunkSize);
  size_t samplesRead = bytesRead / sizeof(int16_t);

  // Process each sample and add to frame buffer
  for (size_t i = 0; i < samplesRead && rxPcmBufferIndex < OPUS_FRAME_SIZE; i++) {
    rxPcmBuffer[rxPcmBufferIndex++] = processRxSample(tempBuffer[i]);
  }

  // When we have a full frame, encode and send
  if (rxPcmBufferIndex >= OPUS_FRAME_SIZE) {
    int encodedSize = encodeOpusFrame(rxPcmBuffer, OPUS_FRAME_SIZE, rxOpusBuffer, OPUS_MAX_PACKET_SIZE);

    if (encodedSize > 0) {
      sendAudio(rxOpusBuffer, encodedSize);
    }

    rxPcmBufferIndex = 0;
  }

  esp_task_wdt_reset();
}
