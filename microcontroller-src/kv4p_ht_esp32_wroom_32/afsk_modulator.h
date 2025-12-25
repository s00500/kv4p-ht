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
#include "globals.h"

// AFSK Bell 202 parameters - use higher sample rate for cleaner waveforms
// At 22050 Hz: 1200 Hz = 18.4 samples/cycle, 2200 Hz = 10.0 samples/cycle
static const int AFSK_SAMPLE_RATE = 22050;  // Higher rate for better AFSK quality
static const int AFSK_MARK_FREQ = 1200;   // Binary 1
static const int AFSK_SPACE_FREQ = 2200;  // Binary 0
static const int AFSK_BAUD_RATE = 1200;
static const float AFSK_SAMPLES_PER_BIT = (float)AFSK_SAMPLE_RATE / AFSK_BAUD_RATE;
static const float AFSK_AMPLITUDE = 0.95f;  // High amplitude for strong signal

// AX.25 flags
static const uint8_t AX25_FLAG = 0x7E;
static const int PREAMBLE_FLAGS = 40;  // Number of flags before packet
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
 * Pre-generates all samples into a buffer, then writes to I2S
 *
 * @param output The I2S output stream (should be configured for 16kHz mono PDM)
 * @param ax25Frame The complete AX.25 frame WITH FCS/CRC already appended
 * @param frameLen Length of the frame including CRC
 */
void transmitAprsPacket(I2SStream& output, const uint8_t* ax25Frame, size_t frameLen) {
  initSineTable();

  // Reset modulator state
  afskPhase = 0;
  currentAfskFreq = AFSK_MARK_FREQ;

  // Calculate max samples needed at 22050 Hz:
  // Preamble: 40 flags * 8 bits * 18.375 samples = ~5880
  // Frame: ~60 bytes * 8 bits * 18.375 samples = ~8820 (with bit stuffing)
  // Postamble: 5 flags * 8 bits * 18.375 samples = ~735
  // Total: ~15400 samples, allocate 20000 to be safe (40KB)
  static const int MAX_AFSK_SAMPLES = 20000;
  int16_t* afskBuffer = (int16_t*)malloc(MAX_AFSK_SAMPLES * sizeof(int16_t));
  if (!afskBuffer) {
    Serial.println("[APRS] ERROR: Failed to allocate AFSK buffer!");
    return;
  }

  Serial.printf("[APRS] Generating AFSK for %d byte frame\n", frameLen);

  // Debug: print first 20 bytes of frame in hex
  Serial.print("[APRS] Frame hex: ");
  for (size_t i = 0; i < min(frameLen, (size_t)20); i++) {
    Serial.printf("%02X ", ax25Frame[i]);
  }
  Serial.println(frameLen > 20 ? "..." : "");

  uint32_t genStart = millis();

  int sampleIndex = 0;

  // Track fractional sample position for accurate timing
  float sampleAccumulator = 0.0f;

  // Helper to add a bit's worth of samples with fractional accumulation
  auto addBit = [&](int bit) {
    // NRZI: toggle on 0
    if (bit == 0) {
      currentAfskFreq = (currentAfskFreq == AFSK_MARK_FREQ) ? AFSK_SPACE_FREQ : AFSK_MARK_FREQ;
    }
    // Generate samples for this bit using fractional accumulation
    float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
    sampleAccumulator += AFSK_SAMPLES_PER_BIT;
    int samplesToGenerate = (int)sampleAccumulator;
    sampleAccumulator -= samplesToGenerate;

    for (int s = 0; s < samplesToGenerate && sampleIndex < MAX_AFSK_SAMPLES; s++) {
      int tableIndex = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
      afskBuffer[sampleIndex++] = sineTable[tableIndex];
      afskPhase += phaseIncrement;
      if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
    }
  };

  // Preamble flags (no bit stuffing)
  for (int f = 0; f < PREAMBLE_FLAGS; f++) {
    // Flag: 01111110 (LSB first)
    addBit(0); addBit(1); addBit(1); addBit(1);
    addBit(1); addBit(1); addBit(1); addBit(0);
  }

  int preambleSamples = sampleIndex;
  Serial.printf("[APRS] Preamble: %d samples\n", preambleSamples);

  // Frame data with bit-stuffing
  int consecutiveOnes = 0;
  for (size_t i = 0; i < frameLen; i++) {
    uint8_t byte = ax25Frame[i];
    for (int b = 0; b < 8; b++) {
      int bit = (byte >> b) & 1;
      addBit(bit);

      // Bit stuffing
      if (bit == 1) {
        consecutiveOnes++;
        if (consecutiveOnes == 5) {
          addBit(0);  // Insert stuffed 0
          consecutiveOnes = 0;
        }
      } else {
        consecutiveOnes = 0;
      }
    }
  }

  int dataSamples = sampleIndex - preambleSamples;
  Serial.printf("[APRS] Data: %d samples\n", dataSamples);

  // Postamble flags (no bit stuffing)
  for (int f = 0; f < POSTAMBLE_FLAGS; f++) {
    addBit(0); addBit(1); addBit(1); addBit(1);
    addBit(1); addBit(1); addBit(1); addBit(0);
  }

  int totalSamples = sampleIndex;
  uint32_t genTime = millis() - genStart;
  Serial.printf("[APRS] Generated %d samples in %d ms\n", totalSamples, genTime);

  // Log sample statistics
  int16_t minSample = 32767, maxSample = -32768;
  for (int i = 0; i < totalSamples; i++) {
    if (afskBuffer[i] < minSample) minSample = afskBuffer[i];
    if (afskBuffer[i] > maxSample) maxSample = afskBuffer[i];
  }
  Serial.printf("[APRS] Sample range: %d to %d\n", minSample, maxSample);

  // Use direct DAC output instead of I2S/PDM for cleaner AFSK
  // ESP32 DAC is 8-bit (0-255), GPIO25 is DAC channel 1
  Serial.println("[APRS] Using direct DAC output for AFSK");

  // Enable DAC output on GPIO25
  dac_output_enable(DAC_CHANNEL_1);

  uint32_t writeStart = millis();

  // Calculate timing: 16000 samples/sec = 62.5 microseconds per sample
  const uint32_t SAMPLE_PERIOD_US = 1000000 / AFSK_SAMPLE_RATE;  // 62 us

  // Output samples directly to DAC with precise timing
  // Use a cycle counter for more precise timing than micros()
  uint32_t cyclesPerSample = 240000000 / AFSK_SAMPLE_RATE;  // CPU cycles at 240MHz
  uint32_t startCycle = ESP.getCycleCount();

  for (int i = 0; i < totalSamples; i++) {
    // Convert 16-bit signed to 8-bit unsigned (DAC range 0-255)
    // afskBuffer[i] is -32768 to +32767, convert to 0-255
    uint8_t dacValue = (uint8_t)((afskBuffer[i] + 32768) >> 8);
    dac_output_voltage(DAC_CHANNEL_1, dacValue);

    // Wait for next sample time using cycle counter
    uint32_t targetCycle = startCycle + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(targetCycle - ESP.getCycleCount()) > 0) {
      // Busy wait
    }

    // Feed watchdog periodically
    if (i % 2000 == 0) esp_task_wdt_reset();
  }

  uint32_t writeTime = millis() - writeStart;
  Serial.printf("[APRS] DAC output: %d samples in %d ms\n", totalSamples, writeTime);

  // Output silence (center value) for tail - 500ms at 22050 Hz = 11025 samples
  for (int i = 0; i < 11025; i++) {
    dac_output_voltage(DAC_CHANNEL_1, 128);
    // Use cycle-based timing for silence too
    uint32_t silenceTarget = ESP.getCycleCount() + cyclesPerSample;
    while ((int32_t)(silenceTarget - ESP.getCycleCount()) > 0);
    if (i % 2000 == 0) esp_task_wdt_reset();
  }

  // Disable DAC to avoid interfering with other audio
  dac_output_disable(DAC_CHANNEL_1);

  // Free the buffer
  free(afskBuffer);

  uint32_t totalTime = millis() - genStart;
  Serial.printf("[APRS] Complete: %d samples, expected %d ms, total %d ms\n",
                totalSamples, totalSamples * 1000 / AFSK_SAMPLE_RATE, totalTime);
}
