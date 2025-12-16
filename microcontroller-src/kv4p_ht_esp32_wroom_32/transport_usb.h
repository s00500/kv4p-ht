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

// USB buffer size (matches existing code)
#define USB_BUFFER_SIZE 2048

/**
 * USB Serial transport implementation.
 * Wraps the Arduino Serial interface for use with the transport abstraction.
 */
class USBTransport : public Transport {
public:
  USBTransport() : _connected(false), _initialized(false) {}

  void begin() override {
    if (_initialized) return;

    Serial.setRxBufferSize(USB_BUFFER_SIZE);
    Serial.setTxBufferSize(USB_BUFFER_SIZE);
    Serial.begin(115200);
    _initialized = true;
    _connected = true;  // Assume connected on USB
  }

  void end() override {
    if (!_initialized) return;
    Serial.end();
    _initialized = false;
    _connected = false;
  }

  size_t write(const uint8_t *data, size_t len) override {
    if (!_initialized) return 0;
    return Serial.write(data, len);
  }

  int available() override {
    if (!_initialized) return 0;
    return Serial.available();
  }

  int read() override {
    if (!_initialized) return -1;
    return Serial.read();
  }

  bool isConnected() override {
    // USB CDC: check DTR or just assume connected if initialized
    // On ESP32, Serial is always "connected" when initialized
    // A more robust check would use USB CDC callbacks
    return _initialized && Serial;
  }

  TransportType getType() override {
    return TRANSPORT_USB;
  }

  size_t getMaxPacketSize() override {
    return USB_BUFFER_SIZE;  // USB has no real MTU limit at this level
  }

private:
  bool _connected;
  bool _initialized;
};
