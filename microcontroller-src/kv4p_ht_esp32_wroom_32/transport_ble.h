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
#include <NimBLEDevice.h>
#include <esp_task_wdt.h>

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
class BLEServerCallbacksImpl : public NimBLEServerCallbacks {
public:
  void onConnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) override;
  void onDisconnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) override;
  void onMTUChange(uint16_t MTU, ble_gap_conn_desc *desc) override;
};

/**
 * BLE Characteristic callbacks for RX data
 */
class BLERxCallbacksImpl : public NimBLECharacteristicCallbacks {
public:
  void onWrite(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc) override;
};

/**
 * BLE Transport implementation using NimBLE-Arduino (ESP-IDF NimBLE stack).
 * Much more memory-efficient than the default Arduino BLE library.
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
                   _connHandle(BLE_HS_CONN_HANDLE_NONE),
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

    Serial.printf("[BLE] NimBLE init starting, free heap: %d\n", ESP.getFreeHeap());

    // Initialize NimBLE
    NimBLEDevice::init(BLE_DEVICE_NAME);

    // Set MTU
    NimBLEDevice::setMTU(BLE_DEFAULT_MTU);

    // Set power level for good range
    NimBLEDevice::setPower(ESP_PWR_LVL_P9);

    // Create BLE Server
    _server = NimBLEDevice::createServer();
    _server->setCallbacks(new BLEServerCallbacksImpl());

    // Create BLE Service
    _service = _server->createService(KV4P_SERVICE_UUID);

    // Create RX Characteristic (phone writes to ESP32)
    _rxChar = _service->createCharacteristic(
      KV4P_RX_CHAR_UUID,
      NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR);
    _rxChar->setCallbacks(new BLERxCallbacksImpl());

    // Create TX Characteristic (ESP32 notifies phone)
    // NimBLE automatically handles the CCCD (2902) descriptor for notify
    _txChar = _service->createCharacteristic(
      KV4P_TX_CHAR_UUID,
      NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::READ);

    // Start service
    _service->start();

    // Start advertising
    NimBLEAdvertising *pAdvertising = NimBLEDevice::getAdvertising();
    pAdvertising->addServiceUUID(KV4P_SERVICE_UUID);
    pAdvertising->setScanResponse(true);
    pAdvertising->setMinPreferred(BLE_CONN_INT_MIN);
    pAdvertising->setMaxPreferred(BLE_CONN_INT_MAX);
    pAdvertising->start();

    _initialized = true;
    Serial.printf("[BLE] NimBLE init complete, free heap: %d\n", ESP.getFreeHeap());
  }

  void end() override {
    if (!_initialized) return;

    NimBLEDevice::stopAdvertising();
    if (_server && _connHandle != BLE_HS_CONN_HANDLE_NONE) {
      _server->disconnect(_connHandle);
    }
    NimBLEDevice::deinit(true);

    _server      = nullptr;
    _service     = nullptr;
    _rxChar      = nullptr;
    _txChar      = nullptr;
    _connected   = false;
    _initialized = false;
    _connHandle  = BLE_HS_CONN_HANDLE_NONE;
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
      _txChar->setValue(data + sent, toSend);
      _txChar->notify();
      sent += toSend;

      // Feed watchdog during long transfers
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
  void onConnect(uint16_t connHandle) {
    _connected = true;
    _connHandle = connHandle;
  }

  void onDisconnect() {
    _connected = false;
    _connHandle = BLE_HS_CONN_HANDLE_NONE;
    // Clear RX buffer on disconnect
    _rxReadIdx  = 0;
    _rxWriteIdx = 0;
    // Restart advertising
    if (_initialized) {
      NimBLEDevice::startAdvertising();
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

  NimBLEServer* getServer() {
    return _server;
  }

private:
  NimBLEServer *_server;
  NimBLEService *_service;
  NimBLECharacteristic *_rxChar;
  NimBLECharacteristic *_txChar;
  bool _connected;
  bool _initialized;
  uint16_t _mtu;
  uint16_t _connHandle;

  // Ring buffer for received data
  uint8_t _rxBuffer[BLE_RX_BUFFER_SIZE];
  volatile size_t _rxReadIdx;
  volatile size_t _rxWriteIdx;
};

// BLE Server Callbacks Implementation
void BLEServerCallbacksImpl::onConnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) {
  Serial.println("[BLE] Client connected");
  if (g_bleTransport) {
    g_bleTransport->onConnect(desc->conn_handle);
  }

  // Request faster connection parameters for low-latency audio
  pServer->updateConnParams(
    desc->conn_handle,
    BLE_CONN_INT_MIN,   // min interval (units of 1.25ms)
    BLE_CONN_INT_MAX,   // max interval
    BLE_CONN_LATENCY,   // latency
    BLE_CONN_TIMEOUT    // timeout (units of 10ms)
  );

  Serial.printf("[BLE] Connection param update requested (min=%.1fms, max=%.1fms)\n",
                BLE_CONN_INT_MIN * 1.25, BLE_CONN_INT_MAX * 1.25);
}

void BLEServerCallbacksImpl::onDisconnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) {
  Serial.printf("[BLE] Client disconnected\n");
  if (g_bleTransport) {
    g_bleTransport->onDisconnect();
  }
}

void BLEServerCallbacksImpl::onMTUChange(uint16_t MTU, ble_gap_conn_desc *desc) {
  Serial.printf("[BLE] MTU changed to: %d\n", MTU);
  if (g_bleTransport) {
    g_bleTransport->onMtuChanged(MTU);
  }
}

// BLE RX Characteristic Callbacks Implementation
void BLERxCallbacksImpl::onWrite(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc) {
  if (g_bleTransport) {
    std::string value = pCharacteristic->getValue();
    if (value.length() > 0) {
      g_bleTransport->onRxData((const uint8_t*)value.data(), value.length());
    }
  }
}
