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
 * Abstract transport interface for communication with host (Android app over USB, iOS app over BLE).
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

  // Number of bytes available to read
  virtual int available() = 0;

  // Read a single byte (-1 if none available)
  virtual int read() = 0;

  // Check if transport is able to deliver data to a host
  virtual bool isConnected() = 0;

  // Get transport type
  virtual TransportType getType() = 0;
};

// Global pointer to active transport (set in main firmware)
extern Transport *activeTransport;

// True while a USB host is talking the binary protocol on Serial. Human-readable Serial output is
// suppressed then, so it does not interleave with protocol frames.
extern bool usbHostActive;

// Human-readable diagnostics on the USB serial port (only when no USB host uses the binary protocol).
#ifndef RELEASE
#define DBG(...)                                \
  do {                                          \
    if (!usbHostActive) Serial.printf(__VA_ARGS__); \
  } while (0)
#else
#define DBG(...) \
  do {           \
  } while (0)
#endif
