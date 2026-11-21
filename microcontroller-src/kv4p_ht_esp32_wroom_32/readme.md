# KV4P-HT Communication Protocol

## Overview

The KV4P-HT protocol defines the communication interface between the microcontroller and external systems. It specifies message structures and command types for data exchange.

## Protocol Version

* **Current Version:** 2.3 (firmware 18)
* **Changelog:**
  * Transports: USB serial (Android) and BLE (iOS) work side by side. The host that last sent a valid frame
    (or, on BLE, subscribed to notifications) is the active one. On BLE, `COMMAND_HELLO` is sent when the
    client subscribes to the TX characteristic.
  * Added `COMMAND_HOST_APRS` (0x0A) and its completion report `COMMAND_APRS_TX_DONE` (0x0A, ESP32 → host).
  * Audio is 16 kHz Opus. RX frames are 20 ms at 24 kbps; TX accepts any Opus frame length up to 120 ms.
  * `COMMAND_HOST_PTT_UP` no longer unkeys immediately: queued TX audio is played out first (see TX audio).
  * Debug builds only: `0x70`–`0x72` host commands and `0x70` raw ADC report (hardware test tooling).

* 2.2
* **Changelog:**
  * Incoming command set now includes COMMAND_HOST_HL (0x08) and COMMAND_HOST_RSSI (0x09).
  * COMMAND_HOST_CONFIG params are bool isHigh (not radioType).
  * COMMAND_VERSION payload includes windowSize, rfModuleType, and features (not hw_ver_t).
 
* 2.1
* **Changelog:**
  * Initial version with core command set.
  * Parameter length field upgraded from 1 byte to 2 bytes (`uint16_t`).
  * Added `COMMAND_WINDOW_UPDATE` **(ESP32 → Android)**.
  * `COMMAND_VERSION` payload now includes `windowSize`, **`rfModuleType`**, and **`features`**.
  * Audio streams are now OPUS encoded.
  * Window-based flow control implemented for all incoming commands, inspired by HTTP/2.

## Packet Structure

Each message consists of the following fields:

| Field             | Size (bytes) | Description                                      |
| ----------------- | ------------ | ------------------------------------------------ |
| Command Delimiter | 4            | Fixed value (`0xDEADBEEF`)                       |
| Command           | 1            | Identifies the request or response               |
| Parameter Length  | 2            | Length of the following parameters (0-65535, LE) |
| Parameters        | 0-2048       | Command-specific data                            |

## Incoming Commands (Android → ESP32)

| Command Code | Name                    | Description                                                    |
| ------------ | ----------------------- | -------------------------------------------------------------- |
| `0x01`       | `COMMAND_HOST_PTT_DOWN` | Push-to-talk activation                                        |
| `0x02`       | `COMMAND_HOST_PTT_UP`   | Push-to-talk deactivation                                      |
| `0x03`       | `COMMAND_HOST_GROUP`    | Set group (parameters required)                                |
| `0x04`       | `COMMAND_HOST_FILTERS`  | Set filters (parameters required)                              |
| `0x05`       | `COMMAND_HOST_STOP`     | Stop current operation                                         |
| `0x06`       | `COMMAND_HOST_CONFIG`   | Configure device (may return version)                          |
| `0x07`       | `COMMAND_HOST_TX_AUDIO` | Receive Tx OPUS audio data (payload required, flow-controlled) |
| `0x08`       | `COMMAND_HOST_HL`       | Set High/Low state (parameters required)                       |
| `0x09`       | `COMMAND_HOST_RSSI`     | Enable/disable RSSI reports (parameters required)              |
| `0x0A`       | `COMMAND_HOST_APRS`     | Transmit one AX.25 frame (with FCS) as 1200 baud AFSK          |

## Outgoing Commands (ESP32 → Android)

| Command Code | Name                    | Description                                 |
| ------------ | ----------------------- | ------------------------------------------- |
| `0x53`       | `COMMAND_SMETER_REPORT` | Reports RSSI level                          |
| `0x44`       | `COMMAND_PHYS_PTT_DOWN` | Physical push-to-talk activation            |
| `0x55`       | `COMMAND_PHYS_PTT_UP`   | Physical push-to-talk deactivation          |
| `0x01`       | `COMMAND_DEBUG_INFO`    | Sends debug info message                    |
| `0x02`       | `COMMAND_DEBUG_ERROR`   | Sends debug error message                   |
| `0x03`       | `COMMAND_DEBUG_WARN`    | Sends debug warning message                 |
| `0x04`       | `COMMAND_DEBUG_DEBUG`   | Sends debug debug-level message             |
| `0x05`       | `COMMAND_DEBUG_TRACE`   | Sends debug trace message                   |
| `0x06`       | `COMMAND_HELLO`         | Hello handshake message                     |
| `0x07`       | `COMMAND_RX_AUDIO`      | Sends Rx OPUS audio data (payload required) |
| `0x08`       | `COMMAND_VERSION`       | Sends firmware version information          |
| `0x09`       | `COMMAND_WINDOW_UPDATE` | Updates available receive window            |
| `0x0A`       | `COMMAND_APRS_TX_DONE`  | APRS transmission finished (1) or rejected (0) |

## Command Parameters

### `COMMAND_VERSION` Parameters

```c
struct version {
  uint16_t     ver;               // 2 bytes
  char         radioModuleStatus; // 1 byte
  size_t       windowSize;        // 4 bytes
  uint8_t      rfModuleType;      // 1 byte (enum)
  uint8_t      features;          // 1 byte (bitmask)
} __attribute__((__packed__));
typedef struct version Version;

// features bitmask
#define FEATURE_HAS_HL      (1 << 0)
#define FEATURE_HAS_PHY_PTT (1 << 1)
```

### `COMMAND_SMETER_REPORT` Parameters

```c
struct rssi {
  uint8_t     rssi; // 1 byte
} __attribute__((__packed__));
typedef struct rssi Rssi;
```

### `COMMAND_HOST_GROUP` Parameters

```c
struct group {
  uint8_t bw;       // 1 byte
  float   freq_tx;  // 4 bytes
  float   freq_rx;  // 4 bytes
  uint8_t ctcss_tx; // 1 byte
  uint8_t squelch;  // 1 byte
  uint8_t ctcss_rx; // 1 byte
} __attribute__((__packed__));
typedef struct group Group;
```

### `COMMAND_HOST_FILTERS` Parameters

```c
struct filters {
  uint8_t flags;  // 1 byte - Uses bitmask for pre, high, and low
} __attribute__((__packed__));
typedef struct filters Filters;

#define FILTER_PRE  (1 << 0) // Bit 0
#define FILTER_HIGH (1 << 1) // Bit 1
#define FILTER_LOW  (1 << 2) // Bit 2
```

### `COMMAND_HOST_CONFIG` Parameters

```c
struct config {
  bool isHigh; // 1 byte
} __attribute__((__packed__));
typedef struct config Config;
```

### `COMMAND_HOST_HL` Parameters

```c
struct hl_state {
  bool isHigh; // 1 byte
} __attribute__((__packed__));
typedef struct hl_state HlState;
```

### `COMMAND_HOST_RSSI` Parameters

```c
struct rssi_state {
  bool on; // 1 byte, true = enable periodic RSSI reports
} __attribute__((__packed__));
typedef struct rssi_state RSSIState;
```

### `COMMAND_WINDOW_UPDATE` Parameters **(ESP32 → Android)**

```c
struct window_update {
  size_t windowSize; // 4 bytes
} __attribute__((__packed__));
typedef struct window_update WindowUpdate;
```

### `COMMAND_HOST_APRS` Parameters

The complete AX.25 UI frame including the 2-byte FCS (CRC-16/X.25, low byte first), 18–400 bytes. The
ESP32 checks the FCS, keys PTT, sends 1.25 s of flags (the SA818 mutes TX audio for 0.55–0.9 s after
PTT), the bit-stuffed NRZI frame and 6 closing flags, waits for playout plus a 120 ms tail, unkeys and
replies with `COMMAND_APRS_TX_DONE(1)`. A frame with a bad length or FCS, or one sent while voice PTT is
held, is answered with `COMMAND_APRS_TX_DONE(0)` and not transmitted. The AFSK level is lower while the
SA818's pre-emphasis filter (`FILTER_PRE`) is on.

## TX audio

* Opus packets are queued (up to 1.2 s). Playout starts 950 ms after PTT, when the SA818 passes audio,
  so nothing the host sends right after `COMMAND_HOST_PTT_DOWN` is lost.
* After `COMMAND_HOST_PTT_UP` the queue is played out, then the carrier stays up 120 ms (the SA818 delays
  audio internally) before unkeying. A new `COMMAND_HOST_PTT_DOWN` during that time continues the
  transmission.
* Gaps in delivery are concealed (Opus PLC, then silence). Peaks are limited to -23.5 dBFS, just under
  the level where the SA818's mic input clips (about 2.9 kHz deviation in wide mode).

## Flow Control

A window-based flow control mechanism, inspired by HTTP/2, is used to regulate the amount of data sent from Android to the ESP32:

1. **Window Size Declaration**:

   * The ESP32 sends a "desired" initial window size in the `COMMAND_VERSION` payload.
   * This typically matches the size of its internal USB receive buffer.

2. **Window Consumption**:

   * Each incoming command from Android reduces the remaining window size by the size of the entire packet.
   * All commands, not just `COMMAND_HOST_TX_AUDIO`, are subject to this flow control.

3. **Blocking on Exhaustion**:

   * If the next packet does not fit in the remaining window, Android must wait until space is available.
   * Effectively, this blocks transmission when `windowSize < packet size`.

4. **Window Replenishment**:

   * Once the ESP32 finishes processing a packet, it sends a `COMMAND_WINDOW_UPDATE` message.
   * This increases the window size, allowing Android to resume transmission.

5. **Optional Implementation**:

   * Implementing flow control is optional.
   * A compliant implementation may ignore windowSize and COMMAND_WINDOW_UPDATE messages entirely.
   * This is primarily useful when dealing with fast data sources like APRS modems that can generate large amounts of audio data rapidly.
   * When audio is sourced from the ADC, it is inherently flow-controlled by the sampling hardware, making software flow control less necessary.

## Command Handling Strategy

* Most commands follow a **fire-and-forget** approach.
* Some commands may trigger a reply (indicated in comments).
* There are no explicit response types; responses are sent as separate commands.
* All ESP32 incoming commands are subject to **window-based flow control**.

## Byte Order and Bit Significance

* All multi-byte fields are encoded in little-endian format.
* Bitmask values follow LSB-first ordering (bit 0 is the least significant).

## Example Packets

### Push-to-talk activation

```
[ 0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x00, 0x00 ]
```

* `0xDEADBEEF`: Command Delimiter
* `0x01`: `COMMAND_HOST_PTT_DOWN`
* `0x00 0x00`: Parameter Length (no parameters)

### Example Debug Message

```
[ 0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x05, 0x00, 'E', 'r', 'r', 'o', 'r' ]
```

* `0xDEADBEEF`: Command Delimiter
* `0x01`: `COMMAND_DEBUG_INFO`
* `0x05 0x00`: Parameter Length (5 bytes)
* `'Error'`: Debug message content
