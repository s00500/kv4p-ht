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

#include <Arduino.h>
#include <DRA818.h>
#include <esp_task_wdt.h>
#include <functional>
#include "globals.h"
#include "transport.h"
#include "debug.h"
#include "led.h"
#include "transport_usb.h"
#include "transport_ble.h"
#include "protocol.h"
#include "opus_codec.h"
#include "rxAudio.h"
#include "txAudio.h"
#include "afsk_modulator.h"
#include "m17_tx.h"
#include "buttons.h"
#include "utils.h"
#include "board.h"

const uint16_t FIRMWARE_VER = 19;  // 18: USB+BLE coexistence, TX jitter buffer/limiter, AFSK via I2S, APRS_TX_DONE
                                   // 19: M17 voice TX (M17_START/VOICE/END, M17_TX_DONE)

const uint32_t RSSI_REPORT_INTERVAL_MS = 100;
const int SA818_RETRIES = 3;

// Transports: USB serial (Android) and BLE (iOS). Whichever host last sent a valid frame (or, for BLE,
// subscribed to notifications) is the active one; replies and audio go there.
USBTransport usbTransport;
BLETransport bleTransport;
Transport *activeTransport = &usbTransport;  // HELLO at boot goes to USB, which is what Android waits for
bool usbHostActive         = false;

DRA818 sa818_vhf(&Serial2, SA818_VHF);
DRA818 sa818_uhf(&Serial2, SA818_UHF);
DRA818 *sa818 = &sa818_vhf;

// Were we able to communicate with the radio module during setup()?
const char RADIO_MODULE_NOT_FOUND = 'x';
const char RADIO_MODULE_FOUND     = 'f';
char radioModuleStatus            = RADIO_MODULE_NOT_FOUND;

boolean rssiOn = true;  // true if RSSI is enabled
uint8_t filterFlags = 0;  // last FILTERS applied to the SA818 (FILTER_PRE etc.)

Debounce squelchDebounce(100);

void onFrame(FrameParser &source, RcvCommand command, uint8_t *params, size_t param_len);
FrameParser usbParser(&usbTransport, &onFrame);
FrameParser bleParser(&bleTransport, &onFrame);

void setMode(Mode newMode) {
  if (mode == newMode) {
    return;
  }
  mode = newMode;
  switch (mode) {
    case MODE_STOPPED:
      _LOGI("MODE_STOPPED (heap %u, largest %u)", ESP.getFreeHeap(), heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
      digitalWrite(hw.pins.pinPtt, HIGH);
      endI2STx();
      endI2SRx();
      break;
    case MODE_RX:
      _LOGI("MODE_RX (heap %u, largest %u)", ESP.getFreeHeap(), heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
      digitalWrite(hw.pins.pinPtt, HIGH);
      squelchDebounce.forceState(true);
      endI2STx();
      initI2SRx();
      break;
    case MODE_TX:
      _LOGI("MODE_TX (heap %u, largest %u)", ESP.getFreeHeap(), heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
      // Start the audio output before keying so it is running (and settled) when the carrier comes up.
      // The SA818 still mutes TX audio for a while after PTT; see TX_RADIO_READY_MS.
      endI2SRx();
      initI2STx();
      txStartTime = millis();
      digitalWrite(hw.pins.pinPtt, LOW);
      break;
  }
}

void setup() {
  usbTransport.begin();  // Serial with protocol-sized buffers; must come before any Serial output
  DBG("\n[BOOT] setup() starting\n");

  boardSetup();

  // Pre-allocate the Opus encoder and decoder before BLE and other allocations fragment the heap.
  if (!initOpusEncoder()) DBG("[BOOT] ERROR: Opus encoder allocation failed\n");
  if (!initOpusDecoder()) DBG("[BOOT] ERROR: Opus decoder allocation failed\n");
  // libopus (NONTHREADSAFE_PSEUDOSTACK) mallocs its scratch area on the first encode/decode. Do that now,
  // while the heap is still contiguous; later the allocation fails and opus asserts.
  {
    static int16_t silence[OPUS_FRAME_SIZE];
    static uint8_t pkt[OPUS_MAX_PACKET_SIZE];
    encodeOpusFrame(silence, OPUS_FRAME_SIZE, pkt, sizeof(pkt));
    opus_encoder_ctl(opusEncoder, OPUS_RESET_STATE);
  }

  // Configure watch dog timer (WDT), which will reset the system if it gets stuck somehow.
  esp_task_wdt_init(10, true);
  esp_task_wdt_add(NULL);
  buttonsSetup();
  // Set up radio module defaults
  pinMode(hw.pins.pinPd, OUTPUT);
  digitalWrite(hw.pins.pinPd, HIGH);  // Power on
  pinMode(hw.pins.pinSq, INPUT);
  pinMode(hw.pins.pinPtt, OUTPUT);
  digitalWrite(hw.pins.pinPtt, HIGH);  // Rx
  if (hw.features.hasHL) {
    pinMode(hw.pins.pinHl, OUTPUT);
    digitalWrite(hw.pins.pinHl, LOW);  // High power
  }
  // Communication with DRA818V radio module via GPIO pins
  Serial2.begin(9600, SERIAL_8N1, hw.pins.pinRfModuleRxd, hw.pins.pinRfModuleTxd);
  Serial2.setTimeout(10);  // Very short so we don't tie up rx audio while reading from radio module (responses are tiny so this is ok)

  txIdleBiasOn();
  // Begin in STOPPED mode
  squelched = (digitalRead(hw.pins.pinSq) == HIGH);
  setMode(MODE_STOPPED);
  ledSetup();
  // Android opens the port (which resets us) and waits ~1 s for HELLO, so send it before BLE init.
  sendHello();
  debugSetup();

  bleTransport.begin();
  DBG("[BOOT] BLE advertising as %s, free heap %u\n", BLE_DEVICE_NAME, ESP.getFreeHeap());
}

void doConfig(Config const &config) {
  _LOGI("CONFIG start (heap %u)", ESP.getFreeHeap());
  sa818 = (hw.rfModuleType == RF_SA818_UHF) ? &sa818_uhf : &sa818_vhf;
  if (hw.features.hasHL) {
    digitalWrite(hw.pins.pinHl, config.isHigh ? LOW : HIGH);
  }
  radioModuleStatus = RADIO_MODULE_NOT_FOUND;
  // The sa818.handshake() has 3 retries internally with 2 seconds between each attempt.
  // We have 3 retries on top of that, so total wait time is up to 20 seconds.
  for (int i = 0; i < 3; i++) {
    esp_task_wdt_reset();
    if (sa818->handshake()) {
      radioModuleStatus = RADIO_MODULE_FOUND;
      sa818->volume(hw.volume);
      sa818->filters(false, false, false);
      filterFlags = 0;
      break;
    }
  }
  uint8_t features = (hw.features.hasHL ? FEATURE_HAS_HL : 0) | (hw.features.hasPhysPTT ? FEATURE_HAS_PHY_PTT : 0);
  sendVersion(FIRMWARE_VER, radioModuleStatus, USB_BUFFER_SIZE, hw.rfModuleType, features);
  _LOGI("CONFIG done (heap %u)", ESP.getFreeHeap());
  esp_task_wdt_reset();
}

// Radio module commands can fail (e.g. a frequency outside the module's band). Retry a few times, but
// never block forever: the watchdog would reboot us and the host would lose its session.
bool sa818Retry(const char *what, std::function<bool()> fn) {
  for (int i = 0; i < SA818_RETRIES; i++) {
    esp_task_wdt_reset();
    if (fn()) return true;
  }
  _LOGE("SA818 %s failed", what);
  return false;
}

uint16_t aprsLeadMs = 0;
uint16_t aprsPreAudioMs = 0;  // silence after keying, before the AFSK starts

void transmitAprs(const uint8_t *frame, size_t len) {
  if (!ax25FrameValid(frame, len)) {
    _LOGE("APRS frame rejected: %u bytes, bad length or FCS", (unsigned)len);
    sendAprsTxDone(false);
    return;
  }
  if (mode == MODE_TX) {  // voice PTT is held; don't key over it
    sendAprsTxDone(false);
    return;
  }
  Mode prev = mode;
  setMode(MODE_TX);  // keys PTT and starts the I2S output
  transmitAx25Frame(frame, len, filterFlags & FILTER_PRE);
  txDrain();
  setMode(prev == MODE_STOPPED ? MODE_STOPPED : MODE_RX);
  sendAprsTxDone(true);
}

void handleCommands(RcvCommand command, uint8_t *params, size_t param_len) {
  switch (command) {
    case COMMAND_HOST_CONFIG:
      if (param_len == sizeof(Config)) {
        Config config;
        memcpy(&config, params, sizeof(Config));
        doConfig(config);
      }
      break;
    case COMMAND_HOST_FILTERS:
      if (param_len == sizeof(Filters)) {
        Filters filters;
        memcpy(&filters, params, sizeof(Filters));
        if (sa818Retry("filters", [&] {
              return sa818->filters((filters.flags & FILTER_PRE), (filters.flags & FILTER_HIGH), (filters.flags & FILTER_LOW));
            })) {
          filterFlags = filters.flags;
        }
      }
      break;
    case COMMAND_HOST_GROUP:
      if (param_len == sizeof(Group)) {
        Group group;
        memcpy(&group, params, sizeof(Group));
        bool ok = sa818Retry("group", [&] {
          return sa818->group(group.bw, group.freq_tx, group.freq_rx, group.ctcss_tx, group.squelch, group.ctcss_rx);
        });
        if (ok && mode == MODE_STOPPED) {
          setMode(MODE_RX);
        }
      }
      break;
    case COMMAND_HOST_STOP:
      setMode(MODE_STOPPED);
      break;
    case COMMAND_HOST_PTT_DOWN:
      if (m17TxActive()) break;  // M17 keys and unkeys by itself
      if (mode == MODE_TX) {
        txCancelRelease();  // re-keyed while the previous transmission was still playing out
      } else {
        setMode(MODE_TX);
      }
      break;
    case COMMAND_HOST_PTT_UP:
      if (m17TxActive()) break;
      if (mode == MODE_TX) {
        txRequestRelease();  // unkeys after the queued audio has been played (see txAudioLoop)
      }
      break;
    case COMMAND_HOST_TX_AUDIO:
      if (mode == MODE_TX && !m17TxActive()) {
        processTxAudio(params, param_len);
      }
      break;
    case COMMAND_HOST_HL:
      if (param_len == sizeof(HlState)) {
        HlState hl;
        memcpy(&hl, params, sizeof(HlState));
        if (hw.features.hasHL) {
          digitalWrite(hw.pins.pinHl, hl.isHigh ? LOW : HIGH);
        }
      }
      break;
    case COMMAND_HOST_RSSI:
      if (param_len == sizeof(RSSIState)) {
        RSSIState rssiState;
        memcpy(&rssiState, params, sizeof(RSSIState));
        rssiOn = rssiState.on;
      }
      break;
    case COMMAND_HOST_APRS:
      // Complete AX.25 frame with FCS; the ESP32 generates the AFSK and handles PTT.
      transmitAprs(params, param_len);
      break;
    case COMMAND_HOST_M17_START: {
      M17Start start;
      if (param_len != sizeof(M17Start)) {
        sendM17TxDone(false, 0, 0, 0);
        break;
      }
      memcpy(&start, params, sizeof(M17Start));
      if (!m17TxStart(start)) sendM17TxDone(false, 0, 0, 0);
      break;
    }
    case COMMAND_HOST_M17_VOICE:
      m17TxVoice(params, param_len);
      break;
    case COMMAND_HOST_M17_END:
      m17TxEnd();
      break;
#ifndef RELEASE
    case COMMAND_HOST_DEBUG_M17:
      if (param_len == sizeof(float) || param_len == sizeof(float) + 1) {
        memcpy(&m17OuterDevHz, params, sizeof(float));
        m17OuterDevHz = constrain(m17OuterDevHz, 200.0f, 3000.0f);
        if (param_len > sizeof(float)) m17EqEnabled = params[sizeof(float)] != 0;
        _LOGI("M17 outer deviation %.0f Hz, equaliser %s", m17OuterDevHz, m17EqEnabled ? "on" : "off");
      }
      break;
    case COMMAND_HOST_DEBUG_TONE:
      if (param_len == sizeof(DebugTone)) {
        DebugTone t;
        memcpy(&t, params, sizeof(t));
        if (!m17ToneStart(t)) sendM17TxDone(false, 0, 0, 0);
      }
      break;
    case COMMAND_HOST_DEBUG_CAPTURE:
      if (param_len == 2) {
        uint16_t n;
        memcpy(&n, params, 2);
        startRxCapture(n);
      }
      break;
    case COMMAND_HOST_DEBUG_ADC:
      if (param_len == 5) {
        memcpy(&rxAdcRateRequest, params, 4);
        rxAdcApll = params[4];
        if (mode == MODE_RX) {
          endI2SRx();
          initI2SRx();
        }
      }
      break;
    case COMMAND_HOST_DEBUG_OPUS:
      if (param_len == 5) {
        uint32_t br;
        memcpy(&br, params, 4);
        opus_encoder_ctl(opusEncoder, OPUS_SET_BITRATE(br));
        opus_encoder_ctl(opusEncoder, OPUS_SET_COMPLEXITY(params[4]));
        if (mode == MODE_RX) {
          endI2SRx();
          initI2SRx();
        }
      }
      break;
#endif
    default:
      break;
  }
  esp_task_wdt_reset();
}

// A valid frame arrived: its transport becomes the active host link.
void onFrame(FrameParser &source, RcvCommand command, uint8_t *params, size_t param_len) {
  if (activeTransport != source.transport) {
    activeTransport = source.transport;
    DBG("[TRANSPORT] host now on %s\n", source.transport == &bleTransport ? "BLE" : "USB");
  }
  usbHostActive = (activeTransport == &usbTransport);
  handleCommands(command, params, param_len);
}

void statsLoop() {
  static uint32_t last = 0;
  if (mode == MODE_RX && millis() - last > 10000) {
    last = millis();
    _LOGI("[STATS] rx frames %u, raw ADC rate %.0f Hz, max loop gap %lld us (%u > 50 ms), max read %lld us, read-wait %.0f%%, opus %.0f%% (core 0), encoder drops %u, heap %u (largest DMA block %u)", rxFramesSent,
        rxRawSamples * 1e6 / (double)(esp_timer_get_time() - rxStartUs), rxMaxReadGapUs, rxLongGaps, rxMaxReadUs,
        100.0 * rxReadWaitUs / (esp_timer_get_time() - rxStartUs), 100.0 * rxEncodeUs / (esp_timer_get_time() - rxStartUs), rxEncoderDrops,
        ESP.getFreeHeap(), heap_caps_get_largest_free_block(MALLOC_CAP_DMA));
  }
}

void rssiLoop() {
  if (rssiOn && mode == MODE_RX) {
    EVERY_N_MILLISECONDS(RSSI_REPORT_INTERVAL_MS) {
      // TODO fix the dra818 library's implementation of rssi(). Right now it just drops the
      // return value from the module, and just tells us success/fail.
      Serial2.println("RSSI?");
      String rssiResponse = Serial2.readString();
      if (rssiResponse.length() > 7) {
        String rssiStr = rssiResponse.substring(5);
        int rssiInt    = rssiStr.toInt();
        if (rssiInt >= 0 && rssiInt <= 255) {
          sendRssi((uint8_t)rssiInt);
        }
      }
    }
    END_EVERY_N_MILLISECONDS();
  }
}

void transportLoop() {
  // A BLE client finished subscribing: it becomes the host and gets the HELLO it is waiting for.
  if (bleTransport.takeSubscribeEvent()) {
    activeTransport = &bleTransport;
    usbHostActive   = false;
    sendHello();
    _LOGI("BLE client subscribed (heap %u, largest %u)", ESP.getFreeHeap(), heap_caps_get_largest_free_block(MALLOC_CAP_8BIT));
  }
  // The BLE host went away: stop the radio (nobody is listening or keying) and fall back to USB.
  if (activeTransport == &bleTransport && !bleTransport.isConnected()) {
    DBG("[TRANSPORT] BLE disconnected (rx audio frames %u, raw ADC rate %.0f Hz, max loop gap %lld us, max read %lld us, dropped frames %u, rx overflows %u)\n",
        rxFramesSent, rxRawSamples * 1e6 / (double)(esp_timer_get_time() - rxStartUs), rxMaxReadGapUs, rxMaxReadUs,
        bleTransport.droppedFrames(), bleTransport.rxOverflows());
    activeTransport = &usbTransport;
    setMode(MODE_STOPPED);
  }
}

void loop() {
  squelched = squelchDebounce.debounce((digitalRead(hw.pins.pinSq) == HIGH));
  debugLoop();
  ledLoop();
  buttonsLoop();
  transportLoop();
  bleTransport.pump();
  usbParser.loop();
  bleParser.loop();
  rxAudioLoop();
  txAudioLoop();
  m17TxLoop();
  rssiLoop();
  statsLoop();
  esp_task_wdt_reset();
}
