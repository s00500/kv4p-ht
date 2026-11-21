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

#define BLE_DEVICE_NAME    "KV4P-HT"
#define BLE_DEFAULT_MTU    512   // Request high MTU (max 517)
#define BLE_RX_BUFFER_SIZE 4096  // Ring buffer for incoming data (~1.5 s of TX audio)
#define BLE_TX_BUFFER_SIZE 8192  // Outgoing queue (~2 s of RX audio) drained as the BLE stack has buffers

// Connection parameters (units of 1.25 ms for intervals, 10 ms for timeout).
// These follow Apple's accessory design guidelines, otherwise iOS rejects the update request and keeps
// its default (30-50 ms) interval: min >= 15 ms, max >= min + 15 ms, timeout 2..6 s.
#define BLE_CONN_INT_MIN 12   // 15 ms
#define BLE_CONN_INT_MAX 24   // 30 ms
#define BLE_CONN_LATENCY 0
#define BLE_CONN_TIMEOUT 300  // 3 s

class BLETransport;
static BLETransport *g_bleTransport = nullptr;

class BLEServerCallbacksImpl : public NimBLEServerCallbacks {
public:
  void onConnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) override;
  void onDisconnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) override;
  void onMTUChange(uint16_t MTU, ble_gap_conn_desc *desc) override;
};

class BLERxCallbacksImpl : public NimBLECharacteristicCallbacks {
public:
  void onWrite(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc) override;
};

class BLETxCallbacksImpl : public NimBLECharacteristicCallbacks {
public:
  void onSubscribe(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc, uint16_t subValue) override;
};

/**
 * BLE transport (iOS app) using NimBLE: GATT server with an RX (write) and a TX (notify) characteristic.
 * The link counts as connected only once the client has subscribed to TX notifications, since anything
 * sent before that (like HELLO) would be lost.
 */
class BLETransport : public Transport {
  friend class BLEServerCallbacksImpl;
  friend class BLERxCallbacksImpl;
  friend class BLETxCallbacksImpl;

public:
  BLETransport() {
    g_bleTransport = this;
  }

  void begin() override {
    if (_initialized) return;
    NimBLEDevice::init(BLE_DEVICE_NAME);
    NimBLEDevice::setMTU(BLE_DEFAULT_MTU);
    NimBLEDevice::setPower(ESP_PWR_LVL_P9);

    _server = NimBLEDevice::createServer();
    _server->setCallbacks(new BLEServerCallbacksImpl());
    _service = _server->createService(KV4P_SERVICE_UUID);
    _rxChar  = _service->createCharacteristic(KV4P_RX_CHAR_UUID, NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR);
    _rxChar->setCallbacks(new BLERxCallbacksImpl());
    _txChar = _service->createCharacteristic(KV4P_TX_CHAR_UUID, NIMBLE_PROPERTY::NOTIFY | NIMBLE_PROPERTY::READ);
    _txChar->setCallbacks(new BLETxCallbacksImpl());
    _service->start();

    NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
    adv->addServiceUUID(KV4P_SERVICE_UUID);
    adv->setScanResponse(true);
    adv->setMinPreferred(BLE_CONN_INT_MIN);
    adv->setMaxPreferred(BLE_CONN_INT_MAX);
    adv->start();
    _initialized = true;
  }

  void end() override {
    if (!_initialized) return;
    NimBLEDevice::stopAdvertising();
    NimBLEDevice::deinit(true);
    _initialized = _connected = _subscribed = false;
    _connHandle = BLE_HS_CONN_HANDLE_NONE;
  }

  // Queues a whole frame for sending; never blocks. The audio loop must not wait for the BLE stack
  // (a stall of >64 ms overflows the ADC DMA and loses received audio). If the queue cannot take the
  // whole frame it is dropped, so the host never sees a partial frame.
  size_t write(const uint8_t *data, size_t len) override {
    if (!isConnected()) return 0;
    if (len > BLE_TX_BUFFER_SIZE - 1 - _txQueued) {
      _droppedFrames++;
      return 0;
    }
    for (size_t i = 0; i < len; i++) {
      _txBuffer[_txTail] = data[i];
      _txTail            = (_txTail + 1) % BLE_TX_BUFFER_SIZE;
    }
    _txQueued += len;
    pump();
    return len;
  }

  // Hand queued bytes to the BLE stack until it runs out of buffers. Called from write() and loop().
  void pump() {
    if (!isConnected()) {
      _txHead = _txTail = _txQueued = 0;
      return;
    }
    size_t chunkSize = _mtu > 23 ? _mtu - 3 : 20;
    uint8_t chunk[BLE_DEFAULT_MTU];
    while (_txQueued > 0) {
      size_t n = min(min(chunkSize, _txQueued), sizeof(chunk));
      for (size_t i = 0; i < n; i++) chunk[i] = _txBuffer[(_txHead + i) % BLE_TX_BUFFER_SIZE];
      os_mbuf *om = ble_hs_mbuf_from_flat(chunk, n);
      if (om == nullptr) return;
      if (ble_gattc_notify_custom(_connHandle, _txChar->getHandle(), om) != 0) return;  // consumes om; retry later
      _txHead = (_txHead + n) % BLE_TX_BUFFER_SIZE;
      _txQueued -= n;
    }
  }

  int available() override {
    size_t w = _rxWriteIdx, r = _rxReadIdx;
    return (w >= r) ? (w - r) : (BLE_RX_BUFFER_SIZE - r + w);
  }

  int read() override {
    if (available() == 0) return -1;
    uint8_t b  = _rxBuffer[_rxReadIdx];
    _rxReadIdx = (_rxReadIdx + 1) % BLE_RX_BUFFER_SIZE;
    return b;
  }

  bool isConnected() override {
    return _initialized && _connected && _subscribed;
  }

  TransportType getType() override {
    return TRANSPORT_BLE;
  }

  // Set when a client (re)subscribes to notifications; consumed by the main loop to send HELLO.
  bool takeSubscribeEvent() {
    bool e          = _subscribeEvent;
    _subscribeEvent = false;
    return e;
  }

  uint32_t droppedFrames() const { return _droppedFrames; }
  uint32_t rxOverflows() const { return _rxOverflows; }

private:
  void onConnect(uint16_t connHandle) {
    _connHandle = connHandle;
    _connected  = true;
    _subscribed = false;
  }

  void onDisconnect() {
    _connected  = false;
    _subscribed = false;
    _connHandle = BLE_HS_CONN_HANDLE_NONE;
    _mtu        = 23;
    // The TX queue belongs to the loop task; pump() clears it once it sees the disconnect.
    _rxReadIdx  = 0;
    _rxWriteIdx = 0;
    if (_initialized) NimBLEDevice::startAdvertising();
  }

  void onSubscribe(uint16_t subValue) {
    _subscribed = (subValue & 0x01) != 0;
    if (_subscribed) _subscribeEvent = true;
  }

  // Runs on the NimBLE host task. Single producer: only advances _rxWriteIdx.
  void onRxData(const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
      size_t next = (_rxWriteIdx + 1) % BLE_RX_BUFFER_SIZE;
      if (next == _rxReadIdx) {  // full: drop the rest rather than racing the consumer
        _rxOverflows++;
        return;
      }
      _rxBuffer[_rxWriteIdx] = data[i];
      _rxWriteIdx            = next;
    }
  }

  NimBLEServer *_server         = nullptr;
  NimBLEService *_service       = nullptr;
  NimBLECharacteristic *_rxChar = nullptr;
  NimBLECharacteristic *_txChar = nullptr;
  volatile bool _connected      = false;
  volatile bool _subscribed     = false;
  volatile bool _subscribeEvent = false;
  bool _initialized             = false;
  volatile uint16_t _mtu        = 23;
  volatile uint16_t _connHandle = BLE_HS_CONN_HANDLE_NONE;
  uint32_t _droppedFrames = 0;

  uint8_t _txBuffer[BLE_TX_BUFFER_SIZE];
  size_t _txHead = 0, _txTail = 0, _txQueued = 0;
  volatile uint32_t _rxOverflows = 0;

  uint8_t _rxBuffer[BLE_RX_BUFFER_SIZE];
  volatile size_t _rxReadIdx  = 0;
  volatile size_t _rxWriteIdx = 0;
};

void BLEServerCallbacksImpl::onConnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) {
  if (g_bleTransport) g_bleTransport->onConnect(desc->conn_handle);
  pServer->updateConnParams(desc->conn_handle, BLE_CONN_INT_MIN, BLE_CONN_INT_MAX, BLE_CONN_LATENCY, BLE_CONN_TIMEOUT);
}

void BLEServerCallbacksImpl::onDisconnect(NimBLEServer *pServer, ble_gap_conn_desc *desc) {
  if (g_bleTransport) g_bleTransport->onDisconnect();
}

void BLEServerCallbacksImpl::onMTUChange(uint16_t MTU, ble_gap_conn_desc *desc) {
  if (g_bleTransport) g_bleTransport->_mtu = MTU;
}

void BLERxCallbacksImpl::onWrite(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc) {
  if (g_bleTransport) {
    NimBLEAttValue value = pCharacteristic->getValue();
    if (value.length() > 0) g_bleTransport->onRxData(value.data(), value.length());
  }
}

void BLETxCallbacksImpl::onSubscribe(NimBLECharacteristic *pCharacteristic, ble_gap_conn_desc *desc, uint16_t subValue) {
  if (g_bleTransport) g_bleTransport->onSubscribe(subValue);
}
