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

// Transport types
enum TransportType {
  TRANSPORT_NONE = 0,
  TRANSPORT_USB,
  TRANSPORT_BLE
};

/**
 * Abstract transport interface for communication with host (Android app).
 * Allows switching between USB serial and BLE without changing protocol code.
 */
class Transport {
public:
  virtual ~Transport() {}

  // Initialize the transport
  virtual void begin() = 0;

  // Shutdown the transport
  virtual void end() = 0;

  // Write data to host
  virtual size_t write(const uint8_t *data, size_t len) = 0;

  // Write a single byte
  virtual size_t write(uint8_t byte) {
    return write(&byte, 1);
  }

  // Number of bytes available to read
  virtual int available() = 0;

  // Read a single byte (-1 if none available)
  virtual int read() = 0;

  // Check if transport is connected to host
  virtual bool isConnected() = 0;

  // Get transport type
  virtual TransportType getType() = 0;

  // Get maximum packet size for this transport (MTU)
  // USB: effectively unlimited, BLE: negotiated MTU - 3
  virtual size_t getMaxPacketSize() {
    return 2048;  // Default to PROTO_MTU
  }
};

// Global pointer to active transport (set in main firmware)
extern Transport *activeTransport;

// Forward declarations for transport implementations
class USBTransport;
class BLETransport;
