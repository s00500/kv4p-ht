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

#include "transport.h"

// USB serial buffer size. Also advertised to the host as the flow control window.
#define USB_BUFFER_SIZE 2048

/**
 * USB Serial transport (Android app). Serial is always open; whether a host is actually speaking the
 * protocol is decided by the protocol layer (a valid frame arrived), not here.
 */
class USBTransport : public Transport {
public:
  void begin() override {
    // Buffer sizes must be set before Serial.begin(), otherwise they are silently ignored and the
    // RX buffer stays at 256 bytes (too small for a full protocol frame).
    Serial.end();
    Serial.setRxBufferSize(USB_BUFFER_SIZE);
    Serial.setTxBufferSize(USB_BUFFER_SIZE);
    Serial.begin(115200);
  }

  void end() override {
    Serial.end();
  }

  size_t write(const uint8_t *data, size_t len) override {
    return Serial.write(data, len);
  }

  int available() override {
    return Serial.available();
  }

  int read() override {
    return Serial.read();
  }

  // Serial can always carry data; a host may or may not be listening.
  bool isConnected() override {
    return true;
  }

  TransportType getType() override {
    return TRANSPORT_USB;
  }
};
