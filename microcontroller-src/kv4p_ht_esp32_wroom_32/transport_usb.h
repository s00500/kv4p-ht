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
  USBTransport() : _connected(false), _initialized(false), _lastDataTime(0) {}

  void begin() override {
    if (_initialized) return;

    Serial.setRxBufferSize(USB_BUFFER_SIZE);
    Serial.setTxBufferSize(USB_BUFFER_SIZE);
    Serial.begin(115200);
    _initialized = true;
    _connected = false;  // Start disconnected, wait for actual data
    _lastDataTime = 0;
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
    int avail = Serial.available();
    if (avail > 0) {
      // Data available means USB host is connected
      _connected = true;
      _lastDataTime = millis();
    }
    return avail;
  }

  int read() override {
    if (!_initialized) return -1;
    int b = Serial.read();
    if (b >= 0) {
      _connected = true;
      _lastDataTime = millis();
    }
    return b;
  }

  bool isConnected() override {
    if (!_initialized) return false;

    // If we've received data recently (within 5 seconds), consider connected
    // This allows USB to take priority when actively in use
    if (_connected && _lastDataTime > 0) {
      if (millis() - _lastDataTime > 5000) {
        // No data for 5 seconds, consider disconnected to allow BLE
        _connected = false;
      }
    }
    return _connected;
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
  unsigned long _lastDataTime;
};
