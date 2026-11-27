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
#include "globals.h"
#include "debug.h"
#include "transport.h"

// Delimeter must also match Android app
const uint8_t COMMAND_DELIMITER[] = {0xDE, 0xAD, 0xBE, 0xEF};
#define DELIMITER_LENGTH sizeof(COMMAND_DELIMITER)
#define REQUIRE_TRIVIALLY_COPYABLE(T) static_assert(std::is_trivially_copyable<T>::value, #T " must be trivially copyable!")

// Incoming commands (Android -> ESP32)
enum RcvCommand {
  COMMAND_RCV_UNKNOWN    = 0x00,
  COMMAND_HOST_PTT_DOWN  = 0x01, // [COMMAND_HOST_PTT_DOWN()]
  COMMAND_HOST_PTT_UP    = 0x02, // [COMMAND_HOST_PTT_UP()]
  COMMAND_HOST_GROUP     = 0x03, // [COMMAND_HOST_GROUP(Group)]
  COMMAND_HOST_FILTERS   = 0x04, // [COMMAND_HOST_FILTERS(Filters)]
  COMMAND_HOST_STOP      = 0x05, // [COMMAND_HOST_STOP()]
  COMMAND_HOST_CONFIG    = 0x06, // [COMMAND_HOST_CONFIG(Config)] -> [COMMAND_VERSION(Version)]
  COMMAND_HOST_TX_AUDIO  = 0x07, // [COMMAND_HOST_TX_AUDIO(uint8_t[])]
  COMMAND_HOST_HL        = 0x08, // [COMMAND_HOST_HL(Hl)]
  COMMAND_HOST_RSSI      = 0x09, // [COMMAND_HOST_RSSI(ON)]
  COMMAND_HOST_APRS      = 0x0A, // [COMMAND_HOST_APRS(uint8_t[])] - AX.25 frame with CRC, ESP32 generates AFSK
  COMMAND_HOST_M17_START = 0x0B, // [COMMAND_HOST_M17_START(M17Start)] - keys up and starts an M17 voice stream
  COMMAND_HOST_M17_VOICE = 0x0C, // [COMMAND_HOST_M17_VOICE(uint8_t[16 * n])] - n stream payloads (40 ms Codec2 3200 each)
  COMMAND_HOST_M17_END   = 0x0D, // [COMMAND_HOST_M17_END()] - send queued payloads, end of stream, unkey
  COMMAND_HOST_DEBUG_CAPTURE = 0x70, // [COMMAND_HOST_DEBUG_CAPTURE(uint16_t samples)] - debug builds only
  COMMAND_HOST_DEBUG_ADC     = 0x71, // [COMMAND_HOST_DEBUG_ADC(uint32_t rate, uint8_t apll)] - debug builds only
  COMMAND_HOST_DEBUG_OPUS    = 0x72, // [COMMAND_HOST_DEBUG_OPUS(uint32_t bitrate, uint8_t complexity)] - debug builds only
  COMMAND_HOST_DEBUG_M17     = 0x73, // [COMMAND_HOST_DEBUG_M17(float outerDeviationHz[, uint8_t equaliser])] - debug builds only
  COMMAND_HOST_DEBUG_TONE    = 0x74, // [COMMAND_HOST_DEBUG_TONE(DebugTone)] - debug builds only
};

// Outgoing commands (ESP32 -> Android)
enum SndCommand {
  COMMAND_SND_UNKNOWN    = 0x00,
  COMMAND_SMETER_REPORT  = 0x53, // [COMMAND_SMETER_REPORT(Rssi)]
  COMMAND_PHYS_PTT_DOWN  = 0x44, // [COMMAND_PHYS_PTT_DOWN()]
  COMMAND_PHYS_PTT_UP    = 0x55, // [COMMAND_PHYS_PTT_UP()]
  COMMAND_DEBUG_INFO     = 0x01, // [COMMAND_DEBUG_INFO(char[])]
  COMMAND_DEBUG_ERROR    = 0x02, // [COMMAND_DEBUG_ERROR(char[])]
  COMMAND_DEBUG_WARN     = 0x03, // [COMMAND_DEBUG_WARN(char[])]
  COMMAND_DEBUG_DEBUG    = 0x04, // [COMMAND_DEBUG_DEBUG(char[])]
  COMMAND_DEBUG_TRACE    = 0x05, // [COMMAND_DEBUG_TRACE(char[])]
  COMMAND_HELLO          = 0x06, // [COMMAND_HELLO()]
  COMMAND_RX_AUDIO       = 0x07, // [COMMAND_RX_AUDIO(int8_t[])]
  COMMAND_VERSION        = 0x08, // [COMMAND_VERSION(Version)]
  COMMAND_WINDOW_UPDATE  = 0x09, // [COMMAND_WINDOW_UPDATE(WindowUpdate)]
  COMMAND_APRS_TX_DONE   = 0x0A, // [COMMAND_APRS_TX_DONE(uint8_t ok)] - sent when a COMMAND_HOST_APRS transmission finished
  COMMAND_M17_TX_DONE    = 0x0B, // [COMMAND_M17_TX_DONE(M17TxDone)] - M17 stream finished (or was rejected)
  COMMAND_DEBUG_RAW_ADC  = 0x70, // [COMMAND_DEBUG_RAW_ADC(uint32_t offset, int16_t[])] - debug builds only
};

// COMMAND_VERSION parameters
struct [[gnu::packed]] Version {
  uint16_t     ver;
  char         radioModuleStatus;
  size_t       windowSize;
  RfModuleType rfModuleType;
  uint8_t      features; 
};
REQUIRE_TRIVIALLY_COPYABLE(Version);
#define FEATURE_HAS_HL      (1 << 0)
#define FEATURE_HAS_PHY_PTT (1 << 1)

// COMMAND_SMETER_REPORT parameters
struct [[gnu::packed]] Rssi {
  uint8_t     rssi;
};
REQUIRE_TRIVIALLY_COPYABLE(Rssi);

// COMMAND_HOST_GROUP parameters
struct [[gnu::packed]] Group {
  uint8_t bw;
  float freq_tx;
  float freq_rx;
  uint8_t ctcss_tx;
  uint8_t squelch;
  uint8_t ctcss_rx;
};
REQUIRE_TRIVIALLY_COPYABLE(Group);

// COMMAND_HOST_FILTERS parameters
struct [[gnu::packed]] Filters {
  uint8_t flags;  // Uses bitmask for pre, high, and low
};
REQUIRE_TRIVIALLY_COPYABLE(Filters);

#define FILTER_PRE  (1 << 0)
#define FILTER_HIGH (1 << 1)
#define FILTER_LOW  (1 << 2)

// COMMAND_HOST_CONFIG parameters
struct [[gnu::packed]] Config { 
  bool isHigh;   
};
REQUIRE_TRIVIALLY_COPYABLE(Config);

// COMMAND_WINDOW_ACK parameters
struct [[gnu::packed]] WindowUpdate {
  size_t size; 
};
REQUIRE_TRIVIALLY_COPYABLE(WindowUpdate);

// COMMAND_HOST_HL parameters
struct [[gnu::packed]] HlState {
  bool isHigh; 
};
REQUIRE_TRIVIALLY_COPYABLE(HlState);

// COMMAND_HOST_RSSI parameters
struct [[gnu::packed]] RSSIState {
  bool on; // true if RSSI is enabled
};
REQUIRE_TRIVIALLY_COPYABLE(RSSIState);

// COMMAND_HOST_M17_START parameters. Callsigns are NUL-padded ASCII, up to 9 characters of the M17
// alphabet (A-Z 0-9 - / . and space); dst "@ALL" is the broadcast address.
struct [[gnu::packed]] M17Start {
  char    src[10];
  char    dst[10];
  uint8_t can;  // channel access number, 0..15
};
REQUIRE_TRIVIALLY_COPYABLE(M17Start);

#define M17_PAYLOAD_BYTES 16  // one stream frame: 2 x 8 bytes of Codec2 3200 (40 ms)

// COMMAND_M17_TX_DONE parameters
struct [[gnu::packed]] M17TxDone {
  uint8_t  ok;         // 0: rejected (bad parameters, or busy transmitting)
  uint16_t frames;     // stream frames sent
  uint16_t underruns;  // frames filled with silence because the host was late
  uint16_t dropped;    // payloads dropped because the queue was full
};
REQUIRE_TRIVIALLY_COPYABLE(M17TxDone);

// COMMAND_HOST_DEBUG_TONE (debug builds): two tones straight into the TX output; amplitudes in Hz of
// wide-mode deviation. Ends with COMMAND_M17_TX_DONE.
struct [[gnu::packed]] DebugTone {
  float f1, a1, f2, a2;
  float seconds;
};
REQUIRE_TRIVIALLY_COPYABLE(DebugTone);

/**
 * Send a command with params via active transport
 * Format: [DELIMITER(4 bytes)] [CMD(1 byte)] [paramLen(2 bytes)] [param data(N bytes)]
 *
 * IMPORTANT: We buffer the entire frame before sending to avoid BLE fragmentation.
 * Multiple small writes would result in multiple BLE notifications, causing latency.
 */
// Static buffer for building frames (header + max payload)
static uint8_t _frameBuf[DELIMITER_LENGTH + 1 + 2 + PROTO_MTU];

void __sendCmdToHost(SndCommand cmd, const uint8_t *params, size_t paramsLen) {
  if (activeTransport == nullptr || !activeTransport->isConnected()) {
    return;  // No active transport
  }
  // Safety check: limit paramsLen to PROTO_MTU
  if (paramsLen > PROTO_MTU) {
    paramsLen = PROTO_MTU;
  }

  // Build complete frame in buffer
  size_t offset = 0;

  // 1. Leading delimiter
  memcpy(_frameBuf + offset, COMMAND_DELIMITER, DELIMITER_LENGTH);
  offset += DELIMITER_LENGTH;

  // 2. Command byte
  _frameBuf[offset++] = (uint8_t)cmd;

  // 3. Parameter length (2 bytes, little-endian)
  uint16_t len = paramsLen;
  memcpy(_frameBuf + offset, &len, sizeof(len));
  offset += sizeof(len);

  // 4. Parameter bytes
  if (paramsLen > 0) {
    memcpy(_frameBuf + offset, params, paramsLen);
    offset += paramsLen;
  }

  // Send complete frame in single write
  activeTransport->write(_frameBuf, offset);
}

void inline __sendCmdToHost(SndCommand cmd) {
  __sendCmdToHost(cmd, NULL, 0);
}

void inline sendHello() {
  __sendCmdToHost(COMMAND_HELLO);
}

void inline sendRssi(uint8_t rssi) {
  Rssi params = {
    .rssi = rssi
  };
  __sendCmdToHost(COMMAND_SMETER_REPORT, (uint8_t*) &params, sizeof(params));
}

void inline sendVersion(uint16_t ver, char radioModuleStatus, size_t windowSize, RfModuleType rfModuleType, uint8_t features) {
  Version params = {
    .ver = ver,
    .radioModuleStatus = radioModuleStatus,
    .windowSize = windowSize,
    .rfModuleType = rfModuleType,
    .features = features,
  };
  __sendCmdToHost(COMMAND_VERSION, (uint8_t*) &params, sizeof(params));
}

void inline sendPhysPttState(bool isPhysPttDown) {
  __sendCmdToHost(isPhysPttDown ? COMMAND_PHYS_PTT_DOWN : COMMAND_PHYS_PTT_UP);
}

void inline sendAudio(const uint8_t *data, size_t len) {
  __sendCmdToHost(COMMAND_RX_AUDIO, data, len);
}

void inline sendAprsTxDone(bool ok) {
  uint8_t v = ok ? 1 : 0;
  __sendCmdToHost(COMMAND_APRS_TX_DONE, &v, 1);
}

void inline sendM17TxDone(bool ok, uint16_t frames, uint16_t underruns, uint16_t dropped) {
  M17TxDone params = {.ok = (uint8_t)(ok ? 1 : 0), .frames = frames, .underruns = underruns, .dropped = dropped};
  __sendCmdToHost(COMMAND_M17_TX_DONE, (uint8_t *)&params, sizeof(params));
}

class FrameParser;
typedef void (*CommandCallback)(FrameParser &source, RcvCommand command, uint8_t *params, size_t param_len);

/**
 * Incremental parser for host->ESP32 frames on one transport. Each transport has its own parser so
 * that interleaved bytes from USB and BLE can never corrupt each other's frames.
 */
class FrameParser {
public:
  FrameParser(Transport *transport, CommandCallback callback)
    : transport(transport), _callback(callback) {}

  Transport *const transport;

  // Processes at most one complete frame per call so other loop work is not starved.
  void loop() {
    while (transport->available() > 0) {
      int b = transport->read();
      if (b < 0) return;
      if (processByte((uint8_t)b)) return;
    }
  }

  // Window ack for the frame just handled, sent back on the transport it came from.
  void sendWindowAck(size_t size) {
    WindowUpdate params = {.size = size};
    uint8_t buf[DELIMITER_LENGTH + 1 + 2 + sizeof(params)];
    memcpy(buf, COMMAND_DELIMITER, DELIMITER_LENGTH);
    buf[DELIMITER_LENGTH] = COMMAND_WINDOW_UPDATE;
    uint16_t len = sizeof(params);
    memcpy(buf + DELIMITER_LENGTH + 1, &len, 2);
    memcpy(buf + DELIMITER_LENGTH + 3, &params, sizeof(params));
    if (transport->isConnected()) transport->write(buf, sizeof(buf));
  }

private:
  CommandCallback _callback;
  uint8_t _matchedDelimiterTokens = 0;
  RcvCommand _command = COMMAND_RCV_UNKNOWN;
  size_t _commandParamLen = 0;
  uint8_t _commandParams[PROTO_MTU];
  size_t _paramIndex = 0;

  inline bool processByte(uint8_t b) {
    if (_matchedDelimiterTokens < DELIMITER_LENGTH) {
      if (b == COMMAND_DELIMITER[_matchedDelimiterTokens]) {
        _matchedDelimiterTokens++;
      } else {
        _matchedDelimiterTokens = (b == COMMAND_DELIMITER[0]) ? 1 : 0;
      }
    } else if (_matchedDelimiterTokens == DELIMITER_LENGTH) {
      _command = (RcvCommand)b;
      _matchedDelimiterTokens++;
    } else if (_matchedDelimiterTokens == DELIMITER_LENGTH + 1) {
      _commandParamLen = b;
      _matchedDelimiterTokens++;
    } else if (_matchedDelimiterTokens == DELIMITER_LENGTH + 2) {
      _commandParamLen |= (b << 8);
      _paramIndex = 0;
      _matchedDelimiterTokens++;
      if (_commandParamLen > PROTO_MTU) {
        resetParser();
        return false;
      }
      if (_commandParamLen == 0) {
        dispatch();
        return true;
      }
    } else {
      _commandParams[_paramIndex++] = b;
      if (_paramIndex == _commandParamLen) {
        dispatch();
        return true;
      }
    }
    return false;
  }

  void dispatch() {
    size_t frameLen = DELIMITER_LENGTH + 1 + 2 + _commandParamLen;
    RcvCommand cmd = _command;
    size_t len = _commandParamLen;
    resetParser();
    _callback(*this, cmd, _commandParams, len);
    sendWindowAck(frameLen);
  }

  void resetParser() {
    _matchedDelimiterTokens = 0;
    _paramIndex = 0;
    _commandParamLen = 0;
  }
};
