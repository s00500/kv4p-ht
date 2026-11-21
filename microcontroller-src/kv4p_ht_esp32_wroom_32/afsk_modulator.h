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
 * Bell 202 AFSK (1200 baud, mark 1200 Hz / space 2200 Hz) generator for APRS / AX.25.
 *
 * Samples go through the same I2S PDM output as voice (txAudio.h), so timing comes from the I2S clock
 * and the level matches the voice path. The host sends a complete AX.25 frame including FCS; the
 * ESP32 adds flags, bit stuffing and NRZI. Generating AFSK here (instead of sending it as Opus audio)
 * keeps the waveform clean: lossy codecs smear the 1200/2200 Hz phase transitions.
 */

#include <Arduino.h>
#include "globals.h"
#include "txAudio.h"

#define AFSK_BAUD       1200
#define AFSK_MARK_HZ    1200
#define AFSK_SPACE_HZ   2200
// Peak amplitude in PDM full-scale units: below the SA818 mic-input clip point (see TX_LIMIT_CEILING),
// -24.3 dBFS, ~2.7 kHz deviation in wide mode. With the SA818's pre-emphasis on, 2200 Hz gets ~+6 dB and
// ran into the radio's deviation limiter (~3.7 kHz), so the level is reduced then: 1200 Hz ~1.4 kHz,
// 2200 Hz ~3 kHz deviation, like a TNC feeding a radio's mic input.
#define AFSK_AMPLITUDE          2000
#define AFSK_AMPLITUDE_PREEMPH  1000
// Flags sent before the frame. The SA818 itself passes no TX audio for ~550 ms after PTT and fades it in
// over ~200 ms; the delay varied between ~0.75 and ~0.95 s until full level in HackRF captures. Receivers
// need some full-level flags after that to settle. Measured with direwolf: 300 ms never decoded.
#define AFSK_TXDELAY_MS 1250
#define AFSK_TAIL_FLAGS 6
#define AX25_FLAG       0x7E
#define AX25_MIN_FRAME  18   // 2 addresses (14) + control + PID + FCS (2)
#define AX25_MAX_FRAME  400

class AfskModulator {
public:
  void begin(float amplitude) {
    amp = amplitude;
    phase = 0;
    tone = AFSK_MARK_HZ;
    bitCount = 0;
    sampleCount = 0;
    ones = 0;
    fill = 0;
  }

  // Raw byte, LSB first, no bit stuffing (flags).
  void sendFlag() {
    for (int i = 0; i < 8; i++) sendBit((AX25_FLAG >> i) & 1);
    ones = 0;
  }

  // Data byte, LSB first, with bit stuffing (a 0 after five consecutive 1s).
  void sendByte(uint8_t b) {
    for (int i = 0; i < 8; i++) {
      int bit = (b >> i) & 1;
      sendBit(bit);
      if (bit) {
        if (++ones == 5) {
          sendBit(0);
          ones = 0;
        }
      } else {
        ones = 0;
      }
    }
  }

  void flush() {
    if (fill) txWriteBlocking(buf, fill);
    fill = 0;
  }

private:
  // NRZI: a 0 toggles the tone, a 1 keeps it. The phase is continuous across tone changes.
  void sendBit(int bit) {
    if (!bit) tone = (tone == AFSK_MARK_HZ) ? AFSK_SPACE_HZ : AFSK_MARK_HZ;
    bitCount++;
    // Exact long-term bit timing: bit n ends at sample floor(n * fs / baud).
    uint32_t end = (uint64_t)bitCount * AUDIO_SAMPLE_RATE / AFSK_BAUD;
    float inc = (float)tone / AUDIO_SAMPLE_RATE;
    while (sampleCount < end) {
      buf[fill++] = (int16_t)(amp * sinf(2.0f * PI * phase));
      phase += inc;
      if (phase >= 1.0f) phase -= 1.0f;
      sampleCount++;
      if (fill == BUF_SAMPLES) flush();
    }
  }

  static const size_t BUF_SAMPLES = 320;
  int16_t buf[BUF_SAMPLES];
  size_t fill = 0;
  float amp = AFSK_AMPLITUDE;
  float phase = 0;
  int tone = AFSK_MARK_HZ;
  uint32_t bitCount = 0, sampleCount = 0;
  int ones = 0;
};

// CRC-16/X.25 as used by the AX.25 FCS. A frame with its FCS appended yields the residue 0xF0B8.
inline uint16_t ax25Crc(const uint8_t *data, size_t len) {
  uint16_t crc = 0xFFFF;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) crc = (crc & 1) ? (crc >> 1) ^ 0x8408 : crc >> 1;
  }
  return crc;
}

inline bool ax25FrameValid(const uint8_t *frame, size_t len) {
  return len >= AX25_MIN_FRAME && len <= AX25_MAX_FRAME && ax25Crc(frame, len) == 0xF0B8;
}

/**
 * Modulate one AX.25 frame (with FCS) into the TX audio path. The caller keys PTT, initializes the
 * TX output and afterwards waits for txDrain().
 */
void transmitAx25Frame(const uint8_t *frame, size_t len, bool radioPreEmphasis) {
  static AfskModulator mod;
  mod.begin(radioPreEmphasis ? AFSK_AMPLITUDE_PREEMPH : AFSK_AMPLITUDE);
  int txdelayFlags = (AFSK_TXDELAY_MS * AFSK_BAUD) / (1000 * 8);
  for (int i = 0; i < txdelayFlags; i++) mod.sendFlag();
  for (size_t i = 0; i < len; i++) mod.sendByte(frame[i]);
  for (int i = 0; i < AFSK_TAIL_FLAGS; i++) mod.sendFlag();
  mod.flush();
}
