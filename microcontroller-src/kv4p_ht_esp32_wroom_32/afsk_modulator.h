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
#include <driver/sigmadelta.h>
#include "globals.h"

// Use sigma-delta for cleaner audio output (vs direct 8-bit DAC)
// Sigma-delta provides better frequency response and less quantization noise
#define USE_SIGMADELTA_OUTPUT 1
#define SIGMADELTA_GPIO GPIO_NUM_25
#define SIGMADELTA_PRESCALE 80  // Clock prescaler for sigma-delta

// AFSK Bell 202 parameters
// At 22050 Hz: 1200 Hz = 18.4 samples/cycle, 2200 Hz = 10 samples/cycle
// Using original sample rate to fit in fragmented heap memory
static const int AFSK_SAMPLE_RATE       = 22050;  // Fits in memory with longer preamble
static const int AFSK_MARK_FREQ         = 1200;   // Binary 1
static const int AFSK_SPACE_FREQ        = 2200;   // Binary 0
static const int AFSK_BAUD_RATE         = 1200;
static const float AFSK_SAMPLES_PER_BIT = (float)AFSK_SAMPLE_RATE / AFSK_BAUD_RATE;
static const float AFSK_AMPLITUDE       = 0.95f;  // High amplitude for strong signal

// AX.25 flags - longer preamble helps receivers lock onto the signal
static const uint8_t AX25_FLAG   = 0x7E;
static const int PREAMBLE_FLAGS  = 50;  // Increased from 40 - fits in ESP32 memory
static const int POSTAMBLE_FLAGS = 8;   // Increased from 5 for cleaner packet end

// AFSK modulator state
static float afskPhase     = 0;
static int currentAfskFreq = AFSK_MARK_FREQ;

// Pre-computed sine table for faster generation
// 512 entries (vs 256) reduces interpolation error for smoother waveforms
static const int SINE_TABLE_SIZE = 512;
static int16_t sineTable[SINE_TABLE_SIZE];
static bool sineTableInitialized = false;

void initSineTable() {
  if (sineTableInitialized) return;
  for (int i = 0; i < SINE_TABLE_SIZE; i++) {
    sineTable[i] = (int16_t)(sin(2.0 * PI * i / SINE_TABLE_SIZE) * 32767 * AFSK_AMPLITUDE);
  }
  sineTableInitialized = true;
}

/**
 * Test function: Output pure sine waves to verify output timing
 * Outputs 500ms of 1200 Hz, then 500ms of 2200 Hz
 * Uses CPU cycle counting for precise timing
 */
void testAfskTones() {
  initSineTable();

  // Use cycle-based timing for precision
  uint32_t cpuFreqHz       = ESP.getCpuFreqMHz() * 1000000UL;
  uint32_t cyclesPerSample = cpuFreqHz / AFSK_SAMPLE_RATE;

  Serial.printf("[AFSK TEST] CPU: %d MHz, cycles/sample: %d\n", ESP.getCpuFreqMHz(), cyclesPerSample);
  Serial.printf("[AFSK TEST] Sample rate: %d Hz\n", AFSK_SAMPLE_RATE);

#if USE_SIGMADELTA_OUTPUT
  Serial.println("[AFSK TEST] Using sigma-delta output");
  sigmadelta_config_t sigmadelta_cfg = {
    .channel             = SIGMADELTA_CHANNEL_0,
    .sigmadelta_duty     = 0,
    .sigmadelta_prescale = SIGMADELTA_PRESCALE,
    .sigmadelta_gpio     = SIGMADELTA_GPIO,
  };
  sigmadelta_config(&sigmadelta_cfg);
#else
  Serial.println("[AFSK TEST] Using direct DAC output");
  dac_output_enable(DAC_CHANNEL_1);
#endif

  Serial.println("[AFSK TEST] Playing 1200 Hz for 500ms...");
  esp_task_wdt_reset();

  // 1200 Hz test tone - 500ms
  float phase        = 0;
  float phaseInc1200 = 2.0f * PI * 1200.0f / AFSK_SAMPLE_RATE;
  int samples500ms   = AFSK_SAMPLE_RATE / 2;  // 500ms worth

  uint32_t startCycle = ESP.getCycleCount();
  uint32_t startMs    = millis();

  for (int i = 0; i < samples500ms; i++) {
    int tableIndex = (int)(phase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
#if USE_SIGMADELTA_OUTPUT
    int8_t duty = (int8_t)((sineTable[tableIndex] * 108) >> 15);
    sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, duty);
#else
    uint8_t dacValue = (uint8_t)((sineTable[tableIndex] + 32768) >> 8);
    dac_output_voltage(DAC_CHANNEL_1, dacValue);
#endif
    phase += phaseInc1200;
    if (phase >= 2.0f * PI) phase -= 2.0f * PI;

    // Precise cycle-based wait
    uint32_t targetCycle = startCycle + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(targetCycle - ESP.getCycleCount()) > 0);
  }

  uint32_t elapsed1200Ms = millis() - startMs;
  Serial.printf("[AFSK TEST] 1200 Hz done in %d ms (expected 500)\n", elapsed1200Ms);

  esp_task_wdt_reset();
  Serial.println("[AFSK TEST] Playing 2200 Hz for 500ms...");

  // 2200 Hz test tone - 500ms
  float phaseInc2200 = 2.0f * PI * 2200.0f / AFSK_SAMPLE_RATE;

  startCycle = ESP.getCycleCount();
  startMs    = millis();

  for (int i = 0; i < samples500ms; i++) {
    int tableIndex = (int)(phase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
#if USE_SIGMADELTA_OUTPUT
    int8_t duty = (int8_t)((sineTable[tableIndex] * 108) >> 15);
    sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, duty);
#else
    uint8_t dacValue = (uint8_t)((sineTable[tableIndex] + 32768) >> 8);
    dac_output_voltage(DAC_CHANNEL_1, dacValue);
#endif
    phase += phaseInc2200;
    if (phase >= 2.0f * PI) phase -= 2.0f * PI;

    uint32_t targetCycle = startCycle + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(targetCycle - ESP.getCycleCount()) > 0);
  }

  uint32_t elapsed2200Ms = millis() - startMs;
  Serial.printf("[AFSK TEST] 2200 Hz done in %d ms (expected 500)\n", elapsed2200Ms);

  // Silence
#if USE_SIGMADELTA_OUTPUT
  sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, 0);
#else
  dac_output_voltage(DAC_CHANNEL_1, 128);
  dac_output_disable(DAC_CHANNEL_1);
#endif

  esp_task_wdt_reset();
  Serial.println("[AFSK TEST] Complete - check spectrogram for 1200/2200 Hz tones");
}

// Generate a single AFSK sample
inline int16_t generateAfskSample() {
  float phaseIncrement = 2.0f * PI * currentAfskFreq / AFSK_SAMPLE_RATE;
  int tableIndex       = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
  int16_t sample       = sineTable[tableIndex];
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
  int bufferIndex   = 0;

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
  afskPhase       = 0;
  currentAfskFreq = AFSK_MARK_FREQ;

  // Calculate max samples needed at 22050 Hz (~18.4 samples/bit):
  // Preamble: 50 flags * 8 bits * 18.4 samples = ~7350
  // Frame: ~50 bytes * 8 bits * 18.4 samples (with stuffing) = ~8300
  // Postamble: 8 flags * 8 bits * 18.4 samples = ~1176
  // Total: ~17000 samples for typical APRS frames (40KB buffer has headroom)
  // Note: Heap is fragmented, so we use smaller buffer that can be allocated
  static const int MAX_AFSK_SAMPLES = 20000;
  int16_t* afskBuffer               = (int16_t*)malloc(MAX_AFSK_SAMPLES * sizeof(int16_t));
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
      int tableIndex            = (int)(afskPhase * SINE_TABLE_SIZE / (2.0f * PI)) & (SINE_TABLE_SIZE - 1);
      afskBuffer[sampleIndex++] = sineTable[tableIndex];
      afskPhase += phaseIncrement;
      if (afskPhase >= 2.0f * PI) afskPhase -= 2.0f * PI;
    }
  };

  // Preamble flags (no bit stuffing)
  for (int f = 0; f < PREAMBLE_FLAGS; f++) {
    // Flag: 01111110 (LSB first)
    addBit(0);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(0);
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
    addBit(0);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(1);
    addBit(0);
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

  // Get actual CPU frequency - CRITICAL: do not hardcode!
  uint32_t cpuFreqHz       = ESP.getCpuFreqMHz() * 1000000UL;
  uint32_t cyclesPerSample = cpuFreqHz / AFSK_SAMPLE_RATE;

  Serial.printf("[APRS] CPU: %d MHz, cycles/sample: %d\n", ESP.getCpuFreqMHz(), cyclesPerSample);

#if USE_SIGMADELTA_OUTPUT
  // Sigma-delta modulation provides cleaner audio than direct 8-bit DAC
  // Better frequency response and less quantization noise
  Serial.println("[APRS] Using sigma-delta output for AFSK");

  sigmadelta_config_t sigmadelta_cfg = {
    .channel             = SIGMADELTA_CHANNEL_0,
    .sigmadelta_duty     = 0,
    .sigmadelta_prescale = SIGMADELTA_PRESCALE,
    .sigmadelta_gpio     = SIGMADELTA_GPIO,
  };
  sigmadelta_config(&sigmadelta_cfg);
#else
  // Fallback to direct DAC output
  Serial.println("[APRS] Using direct DAC output for AFSK");
  dac_output_enable(DAC_CHANNEL_1);
#endif

  uint32_t writeStart = millis();

  // Feed watchdog before starting - we'll be in a tight loop
  esp_task_wdt_reset();

  // Output silence at START - 500ms for radio/receiver to stabilize (TXD)
  // Increased from 300ms - some radios/receivers need more time to lock
  Serial.println("[APRS] Outputting 500ms lead-in silence...");
  int leadInSamples   = (AFSK_SAMPLE_RATE * 500) / 1000;  // 500ms
  uint32_t startCycle = ESP.getCycleCount();
  for (int i = 0; i < leadInSamples; i++) {
#if USE_SIGMADELTA_OUTPUT
    sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, 0);  // Mid-point = silence
#else
    dac_output_voltage(DAC_CHANNEL_1, 128);  // Mid-point = silence
#endif
    uint32_t targetCycle = startCycle + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(targetCycle - ESP.getCycleCount()) > 0);
  }

  esp_task_wdt_reset();
  Serial.println("[APRS] Outputting AFSK data...");

  // Output AFSK data
  uint32_t startMs = millis();
  startCycle       = ESP.getCycleCount();

  for (int i = 0; i < totalSamples; i++) {
#if USE_SIGMADELTA_OUTPUT
    // Convert 16-bit signed to sigma-delta duty (-127 to +127)
    // Scale down slightly to avoid clipping (use 85% of range like ESP32APRS)
    int8_t duty = (int8_t)((afskBuffer[i] * 108) >> 15);  // ~85% of 127
    sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, duty);
#else
    // Convert 16-bit signed to 8-bit unsigned (DAC range 0-255)
    uint8_t dacValue = (uint8_t)((afskBuffer[i] + 32768) >> 8);
    dac_output_voltage(DAC_CHANNEL_1, dacValue);
#endif

    // Wait for next sample time using cycle counter
    uint32_t targetCycle = startCycle + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(targetCycle - ESP.getCycleCount()) > 0);
  }

  // Output silence at END - 300ms tail (increased from 200ms)
  int tailSamples       = (AFSK_SAMPLE_RATE * 300) / 1000;  // 300ms
  uint32_t silenceStart = ESP.getCycleCount();
  for (int i = 0; i < tailSamples; i++) {
#if USE_SIGMADELTA_OUTPUT
    sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, 0);
#else
    dac_output_voltage(DAC_CHANNEL_1, 128);
#endif
    uint32_t silenceTarget = silenceStart + (uint32_t)((uint64_t)(i + 1) * cyclesPerSample);
    while ((int32_t)(silenceTarget - ESP.getCycleCount()) > 0);
  }

  // Feed watchdog after transmission
  esp_task_wdt_reset();

  uint32_t writeTime = millis() - startMs;
  Serial.printf("[APRS] Output: %d samples in %d ms (expected %d ms)\n",
                totalSamples, writeTime, totalSamples * 1000 / AFSK_SAMPLE_RATE);

#if USE_SIGMADELTA_OUTPUT
  // Set to mid-point and leave configured (less setup overhead next time)
  sigmadelta_set_duty(SIGMADELTA_CHANNEL_0, 0);
#else
  // Disable DAC to avoid interfering with other audio
  dac_output_disable(DAC_CHANNEL_1);
#endif

  // Free the buffer
  free(afskBuffer);

  uint32_t totalTime = millis() - genStart;
  Serial.printf("[APRS] Complete: %d samples, expected %d ms, total %d ms\n",
                totalSamples, totalSamples * 1000 / AFSK_SAMPLE_RATE, totalTime);
}
