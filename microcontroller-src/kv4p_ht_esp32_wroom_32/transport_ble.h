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
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <esp_task_wdt.h>
#include <esp_gap_ble_api.h>
#include <queue>

// KV4P BLE Service and Characteristic UUIDs
#define KV4P_SERVICE_UUID "12345678-1234-5678-1234-56789abcdef0"
#define KV4P_RX_CHAR_UUID "12345678-1234-5678-1234-56789abcdef1"  // Phone writes to ESP32
#define KV4P_TX_CHAR_UUID "12345678-1234-5678-1234-56789abcdef2"  // ESP32 notifies phone

// BLE configuration for maximum throughput
#define BLE_DEVICE_NAME "KV4P-HT"
#define BLE_DEFAULT_MTU 512      // Request high MTU (max 517 for BLE 4.2)
#define BLE_RX_BUFFER_SIZE 4096  // Ring buffer for incoming data

// Connection parameters for low latency (units of 1.25ms for intervals)
#define BLE_CONN_INT_MIN 6       // 7.5ms - minimum allowed by BLE spec
#define BLE_CONN_INT_MAX 8       // 10ms - keep tight for audio
#define BLE_CONN_LATENCY 0       // No slave latency - respond every interval
#define BLE_CONN_TIMEOUT 100     // 1000ms supervision timeout

// Forward declaration
class BLETransport;

// Global pointer to BLE transport instance (needed for callbacks)
static BLETransport *g_bleTransport = nullptr;

/**
 * BLE Server callbacks for connection/disconnection events
 */
class BLEServerCallbacksImpl : public BLEServerCallbacks {
public:
  void onConnect(BLEServer *pServer, esp_ble_gatts_cb_param_t *param) override;
  void onDisconnect(BLEServer *pServer) override;
  void onMtuChanged(BLEServer *pServer, esp_ble_gatts_cb_param_t *param) override;
};

/**
 * BLE Characteristic callbacks for RX data
 */
class BLERxCallbacksImpl : public BLECharacteristicCallbacks {
public:
  void onWrite(BLECharacteristic *pCharacteristic) override;
};

/**
 * BLE Transport implementation using ESP32 BLE Arduino library.
 * Implements GATT server with RX (write) and TX (notify) characteristics.
 */
class BLETransport : public Transport {
  friend class BLEServerCallbacksImpl;
  friend class BLERxCallbacksImpl;

public:
  BLETransport() : _server(nullptr),
                   _service(nullptr),
                   _rxChar(nullptr),
                   _txChar(nullptr),
                   _connected(false),
                   _initialized(false),
                   _mtu(23),  // Default BLE MTU
                   _rxReadIdx(0),
                   _rxWriteIdx(0) {
    g_bleTransport = this;
  }

  ~BLETransport() {
    end();
    g_bleTransport = nullptr;
  }

  void begin() override {
    if (_initialized) return;

    // Initialize BLE
    BLEDevice::init(BLE_DEVICE_NAME);

    // Set MTU
    BLEDevice::setMTU(BLE_DEFAULT_MTU);

    // Create BLE Server
    _server = BLEDevice::createServer();
    _server->setCallbacks(new BLEServerCallbacksImpl());

    // Create BLE Service
    _service = _server->createService(KV4P_SERVICE_UUID);

    // Create RX Characteristic (phone writes to ESP32)
    _rxChar = _service->createCharacteristic(
      KV4P_RX_CHAR_UUID,
      BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR);
    _rxChar->setCallbacks(new BLERxCallbacksImpl());

    // Create TX Characteristic (ESP32 notifies phone)
    _txChar = _service->createCharacteristic(
      KV4P_TX_CHAR_UUID,
      BLECharacteristic::PROPERTY_NOTIFY | BLECharacteristic::PROPERTY_READ);
    // Add CCCD descriptor for notifications
    _txChar->addDescriptor(new BLE2902());

    // Start service
    _service->start();

    // Start advertising
    BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
    pAdvertising->addServiceUUID(KV4P_SERVICE_UUID);
    pAdvertising->setScanResponse(true);
    pAdvertising->setMinPreferred(BLE_CONN_INT_MIN);  // 7.5ms connection interval
    pAdvertising->setMaxPreferred(BLE_CONN_INT_MAX);  // 10ms connection interval
    BLEDevice::startAdvertising();

    _initialized = true;
  }

  void end() override {
    if (!_initialized) return;

    BLEDevice::stopAdvertising();
    if (_server) {
      _server->disconnect(_server->getConnId());
    }
    BLEDevice::deinit(true);

    _server      = nullptr;
    _service     = nullptr;
    _rxChar      = nullptr;
    _txChar      = nullptr;
    _connected   = false;
    _initialized = false;
  }

  size_t write(const uint8_t *data, size_t len) override {
    if (!_initialized || !_connected || _txChar == nullptr) {
      return 0;
    }

    // Fragment data if larger than MTU - 3 (ATT header)
    size_t chunkSize = _mtu - 3;
    if (chunkSize < 20) chunkSize = 20;  // Minimum BLE packet

    size_t sent = 0;
    while (sent < len) {
      size_t toSend = min(chunkSize, len - sent);
      _txChar->setValue((uint8_t *)(data + sent), toSend);
      _txChar->notify();
      sent += toSend;

      // Feed watchdog during long transfers (no delay - BLE handles flow control)
      if (sent < len) {
        esp_task_wdt_reset();
      }
    }
    return sent;
  }

  int available() override {
    if (!_initialized) return 0;

    // Calculate bytes in ring buffer
    if (_rxWriteIdx >= _rxReadIdx) {
      return _rxWriteIdx - _rxReadIdx;
    } else {
      return BLE_RX_BUFFER_SIZE - _rxReadIdx + _rxWriteIdx;
    }
  }

  int read() override {
    if (!_initialized || available() == 0) return -1;

    uint8_t byte = _rxBuffer[_rxReadIdx];
    _rxReadIdx   = (_rxReadIdx + 1) % BLE_RX_BUFFER_SIZE;
    return byte;
  }

  bool isConnected() override {
    return _initialized && _connected;
  }

  TransportType getType() override {
    return TRANSPORT_BLE;
  }

  size_t getMaxPacketSize() override {
    return _mtu - 3;  // MTU minus ATT header
  }

  // Called by BLE callbacks
  void onConnect() {
    _connected = true;
  }

  void onDisconnect() {
    _connected = false;
    // Clear RX buffer on disconnect
    _rxReadIdx  = 0;
    _rxWriteIdx = 0;
    // Restart advertising
    if (_initialized) {
      BLEDevice::startAdvertising();
    }
  }

  void onMtuChanged(uint16_t mtu) {
    _mtu = mtu;
  }

  void onRxData(const uint8_t *data, size_t len) {
    // Add data to ring buffer
    for (size_t i = 0; i < len; i++) {
      size_t nextWrite = (_rxWriteIdx + 1) % BLE_RX_BUFFER_SIZE;
      if (nextWrite != _rxReadIdx) {  // Buffer not full
        _rxBuffer[_rxWriteIdx] = data[i];
        _rxWriteIdx            = nextWrite;
      } else {
        // Buffer overflow - drop oldest data
        _rxReadIdx             = (_rxReadIdx + 1) % BLE_RX_BUFFER_SIZE;
        _rxBuffer[_rxWriteIdx] = data[i];
        _rxWriteIdx            = nextWrite;
      }
    }
  }

private:
  BLEServer *_server;
  BLEService *_service;
  BLECharacteristic *_rxChar;
  BLECharacteristic *_txChar;
  bool _connected;
  bool _initialized;
  uint16_t _mtu;

  // Ring buffer for received data
  uint8_t _rxBuffer[BLE_RX_BUFFER_SIZE];
  volatile size_t _rxReadIdx;
  volatile size_t _rxWriteIdx;
};

// BLE Server Callbacks Implementation
void BLEServerCallbacksImpl::onConnect(BLEServer *pServer, esp_ble_gatts_cb_param_t *param) {
  Serial.println("[BLE] Client connected");
  if (g_bleTransport) {
    g_bleTransport->onConnect();
  }

  // Request faster connection parameters for low-latency audio
  esp_ble_conn_update_params_t conn_params;
  memset(&conn_params, 0, sizeof(conn_params));

  // Copy peer address from connection parameters
  memcpy(conn_params.bda, param->connect.remote_bda, sizeof(esp_bd_addr_t));

  conn_params.min_int = BLE_CONN_INT_MIN;  // 7.5ms
  conn_params.max_int = BLE_CONN_INT_MAX;  // 10ms
  conn_params.latency = BLE_CONN_LATENCY;  // 0
  conn_params.timeout = BLE_CONN_TIMEOUT;  // 1000ms

  // Small delay to let connection stabilize
  delay(50);

  esp_err_t err = esp_ble_gap_update_conn_params(&conn_params);
  Serial.printf("[BLE] Connection param update requested: %s (min=%.1fms, max=%.1fms)\n",
                err == ESP_OK ? "OK" : "FAILED",
                BLE_CONN_INT_MIN * 1.25, BLE_CONN_INT_MAX * 1.25);
}

void BLEServerCallbacksImpl::onDisconnect(BLEServer *pServer) {
  Serial.println("[BLE] Client DISCONNECTED!");
  if (g_bleTransport) {
    g_bleTransport->onDisconnect();
  }
}

void BLEServerCallbacksImpl::onMtuChanged(BLEServer *pServer, esp_ble_gatts_cb_param_t *param) {
  Serial.println("[BLE] MTU changed callback");
  // Use pServer to get MTU instead of param to avoid potential issues
  if (g_bleTransport && pServer != nullptr) {
    uint16_t mtu = pServer->getPeerMTU(pServer->getConnId());
    Serial.printf("[BLE] MTU: %d\n", mtu);
    if (mtu > 0) {
      g_bleTransport->onMtuChanged(mtu);
    }
  }
}

// BLE RX Characteristic Callbacks Implementation
void BLERxCallbacksImpl::onWrite(BLECharacteristic *pCharacteristic) {
  if (g_bleTransport) {
    std::string value = pCharacteristic->getValue();
    if (value.length() > 0) {
      g_bleTransport->onRxData((const uint8_t *)value.data(), value.length());
    }
  }
}
