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
#include "globals.h"

// AFSK Bell 202 parameters
static const int AFSK_SAMPLE_RATE = 16000;
static const int AFSK_MARK_FREQ = 1200;   // Binary 1
static const int AFSK_SPACE_FREQ = 2200;  // Binary 0
static const int AFSK_BAUD_RATE = 1200;
static const float AFSK_SAMPLES_PER_BIT = (float)AFSK_SAMPLE_RATE / AFSK_BAUD_RATE;
static const float AFSK_AMPLITUDE = 0.8f;

// AX.25 flags
static const uint8_t AX25_FLAG = 0x7E;
static const int PREAMBLE_FLAGS = 80;  // Number of flags before packet (increased for better sync)
static const int POSTAMBLE_FLAGS = 5;  // Number of flags after packet

// AFSK modulator state
static float afskPhase = 0;
static int currentAfskFreq = AFSK_MARK_FREQ;

// Pre-computed sine table for faster generation
static const int SINE_TABLE_SIZE = 256;
static int16_t sineTable[SINE_TABLE_SIZE];
static bool sineTableInitialized = false;

void initSineTable() {
  if (sineTableInitialized) return;
  for (int i = 0; i < SINE_TABLE_SIZE; i++) {
    sineTable[i] = (int16_t)(sin(2.0 * PI * i / SINE_TABLE_SIZE) * 32767 * AFSK_AMPLITUDE);
  }
  sineTableInitialized = true;
}

// Generate a single AFSK sample
inline int16_t generateAfskSample() {
  float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
  int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
  int16_t sample = sineTable[tableIndex];
  afskPhase += phaseIncrement;
  if (afskPhase >= 2.0f * PI) {
    afskPhase -= 2.0f * PI;
  }
  return sample;
}

// Generate AFSK samples for one bit and write to I2S
// Uses NRZI encoding: 0 = toggle frequency, 1 = keep frequency
void generateBitSamples(I2SStream& output, int bit, int16_t* buffer, int bufferSize) {
  // NRZI: toggle on 0, stay on 1
  if (bit == 0) {
    currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
  }

  int samplesForBit = (int)AFSK_SAMPLES_PER_BIT;
  int bufferIndex = 0;

  for (int i = 0; i < samplesForBit; i++) {
    buffer[bufferIndex++] = generateAfskSample();

    // Write when buffer is full
    if (bufferIndex >= bufferSize) {
      output.write((uint8_t*)buffer, bufferIndex * sizeof(int16_t));
      bufferIndex = 0;
    }
  }

  // Write remaining samples
  if (bufferIndex > 0) {
    output.write((uint8_t*)buffer, bufferIndex * sizeof(int16_t));
  }
}

// Generate AFSK for a single byte with bit-stuffing state
// Returns number of consecutive 1s for bit-stuffing tracking
int generateByteSamples(I2SStream& output, uint8_t byte, int consecutiveOnes, int16_t* buffer, int bufferSize) {
  for (int i = 0; i < 8; i++) {
    int bit = (byte >> i) & 1;
    generateBitSamples(output, bit, buffer, bufferSize);

    if (bit == 1) {
      consecutiveOnes++;
      if (consecutiveOnes == 5) {
        // Bit stuffing: insert a 0 after 5 consecutive 1s
        generateBitSamples(output, 0, buffer, bufferSize);
        consecutiveOnes = 0;
      }
    } else {
      consecutiveOnes = 0;
    }
  }
  return consecutiveOnes;
}

// Generate AFSK for flag byte (no bit-stuffing)
void generateFlagSamples(I2SStream& output, int16_t* buffer, int bufferSize) {
  // Flag pattern: 01111110 (LSB first)
  const int flagBits[] = {0, 1, 1, 1, 1, 1, 1, 0};
  for (int i = 0; i < 8; i++) {
    generateBitSamples(output, flagBits[i], buffer, bufferSize);
  }
}

/**
 * Transmit an AX.25/APRS packet using AFSK modulation
 *
 * @param output The I2S output stream (should be configured for 16kHz mono)
 * @param ax25Frame The complete AX.25 frame WITH FCS/CRC already appended
 * @param frameLen Length of the frame including CRC
 */
void transmitAprsPacket(I2SStream& output, const uint8_t* ax25Frame, size_t frameLen) {
  initSineTable();

  // Reset modulator state
  afskPhase = 0;
  currentAfskFreq = AFSK_MARK_FREQ;

  // Larger audio buffer for more efficient I2S writes
  static const int AUDIO_BUFFER_SIZE = 256;
  int16_t audioBuffer[AUDIO_BUFFER_SIZE];
  int bufferIndex = 0;

  // Helper to flush buffer to I2S
  auto flushBuffer = [&]() {
    if (bufferIndex > 0) {
      size_t bytesToWrite = bufferIndex * sizeof(int16_t);
      size_t written = 0;
      while (written < bytesToWrite) {
        size_t w = output.write((uint8_t*)audioBuffer + written, bytesToWrite - written);
        written += w;
        if (w == 0) {
          delay(1);  // Small delay if buffer full
        }
      }
      bufferIndex = 0;
    }
  };

  // Helper to add sample to buffer
  auto addSample = [&](int16_t sample) {
    audioBuffer[bufferIndex++] = sample;
    if (bufferIndex >= AUDIO_BUFFER_SIZE) {
      flushBuffer();
    }
  };

  Serial.printf("[APRS] Transmitting %d byte frame with AFSK\n", frameLen);
  uint32_t startTime = millis();

  int totalSamples = 0;

  // Generate all AFSK samples
  // Preamble flags
  for (int f = 0; f < PREAMBLE_FLAGS; f++) {
    // Flag: 01111110 (LSB first)
    const int flagBits[] = {0, 1, 1, 1, 1, 1, 1, 0};
    for (int b = 0; b < 8; b++) {
      // NRZI: toggle on 0
      if (flagBits[b] == 0) {
        currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
      }
      // Generate samples for this bit
      float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
      for (int s = 0; s < (int)AFSK_SAMPLES_PER_BIT; s++) {
        int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
        addSample(sineTable[tableIndex]);
        afskPhase += phaseIncrement;
        if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
        totalSamples++;
      }
    }
    if (f % 20 == 0) esp_task_wdt_reset();
  }

  Serial.printf("[APRS] Preamble done, %d samples\n", totalSamples);

  // Frame data with bit-stuffing
  int consecutiveOnes = 0;
  for (size_t i = 0; i < frameLen; i++) {
    uint8_t byte = ax25Frame[i];
    for (int b = 0; b < 8; b++) {
      int bit = (byte >> b) & 1;

      // NRZI: toggle on 0
      if (bit == 0) {
        currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
      }

      // Generate samples for this bit
      float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
      for (int s = 0; s < (int)AFSK_SAMPLES_PER_BIT; s++) {
        int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
        addSample(sineTable[tableIndex]);
        afskPhase += phaseIncrement;
        if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
        totalSamples++;
      }

      // Bit stuffing
      if (bit == 1) {
        consecutiveOnes++;
        if (consecutiveOnes == 5) {
          // Insert 0 bit (with NRZI toggle)
          currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
          float phaseInc = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
          for (int s = 0; s < (int)AFSK_SAMPLES_PER_BIT; s++) {
            int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
            addSample(sineTable[tableIndex]);
            afskPhase += phaseInc;
            if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
            totalSamples++;
          }
          consecutiveOnes = 0;
        }
      } else {
        consecutiveOnes = 0;
      }
    }
    if (i % 10 == 0) esp_task_wdt_reset();
  }

  Serial.printf("[APRS] Data done, %d samples\n", totalSamples);

  // Postamble flags
  for (int f = 0; f < POSTAMBLE_FLAGS; f++) {
    const int flagBits[] = {0, 1, 1, 1, 1, 1, 1, 0};
    for (int b = 0; b < 8; b++) {
      if (flagBits[b] == 0) {
        currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
      }
      float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
      for (int s = 0; s < (int)AFSK_SAMPLES_PER_BIT; s++) {
        int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
        addSample(sineTable[tableIndex]);
        afskPhase += phaseIncrement;
        if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
        totalSamples++;
      }
    }
  }

  // Flush any remaining samples
  flushBuffer();

  // Add silence padding at the end to ensure I2S buffer drains
  // I2S has internal buffering, so we need extra time
  memset(audioBuffer, 0, sizeof(audioBuffer));
  for (int i = 0; i < 50; i++) {  // ~800ms of silence padding
    output.write((uint8_t*)audioBuffer, sizeof(audioBuffer));
    if (i % 10 == 0) esp_task_wdt_reset();
  }

  uint32_t duration = millis() - startTime;
  Serial.printf("[APRS] AFSK complete: %d samples in %d ms (expected %d ms)\n",
                totalSamples, duration, totalSamples * 1000 / AFSK_SAMPLE_RATE);
}
