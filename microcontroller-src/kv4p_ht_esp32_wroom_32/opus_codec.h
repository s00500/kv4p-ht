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
#include <opus.h>
#include "globals.h"

// Opus codec configuration (matching espwalkie proven settings)
#define OPUS_FRAME_SIZE         320     // 20ms at 16kHz
#define OPUS_MAX_PACKET_SIZE    128
#define OPUS_BITRATE            8000    // 8 kbps
#define OPUS_COMPLEXITY         3       // 0-10, lower = faster

// Aligned buffer for PCM data (4-byte alignment required by Opus)
static int16_t __attribute__((aligned(4))) pcmEncodeBuffer[OPUS_FRAME_SIZE];
static int16_t __attribute__((aligned(4))) pcmDecodeBuffer[OPUS_FRAME_SIZE];
static uint8_t __attribute__((aligned(4))) opusEncodeBuffer[OPUS_MAX_PACKET_SIZE];

// Opus encoder/decoder instances
static OpusEncoder* opusEncoder = nullptr;
static OpusDecoder* opusDecoder = nullptr;

// Initialize Opus encoder
inline bool initOpusEncoder() {
    if (opusEncoder != nullptr) {
        Serial.println("[OPUS] Encoder already initialized");
        return true;
    }

    int error;
    opusEncoder = opus_encoder_create(AUDIO_SAMPLE_RATE, 1, OPUS_APPLICATION_VOIP, &error);

    if (error != OPUS_OK || opusEncoder == nullptr) {
        Serial.printf("[OPUS] Failed to create encoder: %s\n", opus_strerror(error));
        return false;
    }

    // Configure encoder (espwalkie-proven settings)
    opus_encoder_ctl(opusEncoder, OPUS_SET_BITRATE(OPUS_BITRATE));
    opus_encoder_ctl(opusEncoder, OPUS_SET_COMPLEXITY(OPUS_COMPLEXITY));
    opus_encoder_ctl(opusEncoder, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
    opus_encoder_ctl(opusEncoder, OPUS_SET_DTX(0));           // Disable discontinuous transmission
    opus_encoder_ctl(opusEncoder, OPUS_SET_VBR(1));           // Enable variable bitrate
    opus_encoder_ctl(opusEncoder, OPUS_SET_INBAND_FEC(0));    // Disable FEC for low latency

    Serial.printf("[OPUS] Encoder initialized: %d Hz, %d bps, complexity %d\n",
                  AUDIO_SAMPLE_RATE, OPUS_BITRATE, OPUS_COMPLEXITY);
    return true;
}

// Deinitialize Opus encoder
inline void deinitOpusEncoder() {
    if (opusEncoder != nullptr) {
        opus_encoder_destroy(opusEncoder);
        opusEncoder = nullptr;
        Serial.println("[OPUS] Encoder destroyed");
    }
}

// Initialize Opus decoder
inline bool initOpusDecoder() {
    if (opusDecoder != nullptr) {
        Serial.println("[OPUS] Decoder already initialized");
        return true;
    }

    int error;
    opusDecoder = opus_decoder_create(AUDIO_SAMPLE_RATE, 1, &error);

    if (error != OPUS_OK || opusDecoder == nullptr) {
        Serial.printf("[OPUS] Failed to create decoder: %s\n", opus_strerror(error));
        return false;
    }

    Serial.printf("[OPUS] Decoder initialized: %d Hz\n", AUDIO_SAMPLE_RATE);
    return true;
}

// Deinitialize Opus decoder
inline void deinitOpusDecoder() {
    if (opusDecoder != nullptr) {
        opus_decoder_destroy(opusDecoder);
        opusDecoder = nullptr;
        Serial.println("[OPUS] Decoder destroyed");
    }
}

// Encode PCM samples to Opus
// Returns encoded size, or -1 on error
inline int encodeOpusFrame(const int16_t* pcmInput, int frameSize, uint8_t* opusOutput, int maxOutputSize) {
    if (opusEncoder == nullptr) {
        Serial.println("[OPUS] Encoder not initialized");
        return -1;
    }

    int encodedBytes = opus_encode(opusEncoder, pcmInput, frameSize, opusOutput, maxOutputSize);

    if (encodedBytes < 0) {
        Serial.printf("[OPUS] Encode error: %s\n", opus_strerror(encodedBytes));
        return -1;
    }

    return encodedBytes;
}

// Decode Opus to PCM samples
// Returns decoded sample count, or -1 on error
inline int decodeOpusFrame(const uint8_t* opusInput, int inputSize, int16_t* pcmOutput, int maxSamples) {
    if (opusDecoder == nullptr) {
        Serial.println("[OPUS] Decoder not initialized");
        return -1;
    }

    int decodedSamples;

    if (opusInput == nullptr || inputSize == 0) {
        // Packet loss concealment
        decodedSamples = opus_decode(opusDecoder, nullptr, 0, pcmOutput, maxSamples, 0);
    } else {
        decodedSamples = opus_decode(opusDecoder, opusInput, inputSize, pcmOutput, maxSamples, 0);
    }

    if (decodedSamples < 0) {
        Serial.printf("[OPUS] Decode error: %s\n", opus_strerror(decodedSamples));
        return -1;
    }

    return decodedSamples;
}
