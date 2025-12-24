# 1 "/var/folders/42/lb9c5c_146s_9kn_xzmymgfm0000gn/T/tmp4k1stusg"
#include <Arduino.h>
# 1 "/Users/lb/Desktop/z_Projects/kv4p-ht/microcontroller-src/kv4p_ht_esp32_wroom_32/kv4p_ht_esp32_wroom_32.ino"
# 19 "/Users/lb/Desktop/z_Projects/kv4p-ht/microcontroller-src/kv4p_ht_esp32_wroom_32/kv4p_ht_esp32_wroom_32.ino"
#include <Arduino.h>
#include <DRA818.h>
#include <esp_task_wdt.h>
#include "globals.h"
#include "debug.h"
#include "led.h"
#include "transport.h"
#include "transport_usb.h"
#include "transport_ble.h"
#include "protocol.h"
#include "opus_codec.h"
#include "rxAudio.h"
#include "txAudio.h"
#include "afsk_modulator.h"
#include "buttons.h"
#include "utils.h"
#include "board.h"

const uint16_t FIRMWARE_VER = 17;


#define BLE_ONLY_MODE true

const uint32_t RSSI_REPORT_INTERVAL_MS = 100;


USBTransport usbTransport;
BLETransport bleTransport;
Transport *activeTransport = nullptr;

DRA818 sa818_vhf(&Serial2, SA818_VHF);
DRA818 sa818_uhf(&Serial2, SA818_UHF);
DRA818 &sa818 = sa818_vhf;


const char RADIO_MODULE_NOT_FOUND = 'x';
const char RADIO_MODULE_FOUND = 'f';
char radioModuleStatus = RADIO_MODULE_NOT_FOUND;

boolean rssiOn = true;

Debounce squelchDebounce(100);
void setMode(Mode newMode);
void setup();
void doConfig(Config const &config);
void handleCommands(RcvCommand command, uint8_t *params, size_t param_len);
void rssiLoop();
void transportLoop();
void loop();
#line 62 "/Users/lb/Desktop/z_Projects/kv4p-ht/microcontroller-src/kv4p_ht_esp32_wroom_32/kv4p_ht_esp32_wroom_32.ino"
void setMode(Mode newMode) {
  if (mode == newMode) {
    return;
  }
  mode = newMode;
  switch (mode) {
    case MODE_STOPPED:
      _LOGI("MODE_STOPPED");
      digitalWrite(hw.pins.pinPtt, HIGH);
      endI2STx();
      endI2SRx();
      break;
    case MODE_RX:
      _LOGI("MODE_RX");
      digitalWrite(hw.pins.pinPtt, HIGH);
      squelchDebounce.forceState(true);
      endI2STx();
      initI2SRx();
      break;
    case MODE_TX:
      _LOGI("MODE_TX");
      txStartTime = millis();
      digitalWrite(hw.pins.pinPtt, LOW);
      endI2SRx();
      initI2STx();
      break;
  }
}

void setup() {

  Serial.begin(115200);
  delay(100);
  Serial.println("\n\n[BOOT] setup() starting...");
  Serial.flush();

  boardSetup();
  Serial.println("[BOOT] boardSetup done");
  Serial.flush();



  Serial.printf("[BOOT] Pre-allocating Opus codecs, free heap: %d\n", ESP.getFreeHeap());
  Serial.flush();
  if (!initOpusEncoder()) {
    Serial.println("[BOOT] ERROR: Failed to pre-allocate Opus encoder!");
  }
  if (!initOpusDecoder()) {
    Serial.println("[BOOT] ERROR: Failed to pre-allocate Opus decoder!");
  }
  Serial.printf("[BOOT] Opus codecs allocated, free heap: %d\n", ESP.getFreeHeap());
  Serial.flush();


  usbTransport.begin();
#if BLE_ONLY_MODE
  activeTransport = nullptr;
#else
  activeTransport = &usbTransport;
#endif

  Serial.println();
  Serial.println("===== kv4p serial output =====");
  Serial.println("This port will emit binary data using the kv4p protocol.");
  Serial.println("You will see watchdog resets - this is expected behavior.");
  Serial.println("Use `logcat` or a kv4p decoder to view readable logs.");
  Serial.println("More info: https://github.com/VanceVagell/kv4p-ht/blob/main/microcontroller-src/kv4p_ht_esp32_wroom_32/readme.md");
  Serial.println("BLE support enabled - device name: KV4P-HT");
  Serial.println("==============================");


  Serial.println("[BOOT] Starting BLE...");
  Serial.flush();
  bleTransport.begin();
  Serial.println("[BOOT] BLE started");
  Serial.flush();


  esp_task_wdt_init(10, true);
  esp_task_wdt_add(NULL);
  buttonsSetup();

  pinMode(hw.pins.pinPd, OUTPUT);
  digitalWrite(hw.pins.pinPd, HIGH);
  pinMode(hw.pins.pinSq, INPUT);
  pinMode(hw.pins.pinPtt, OUTPUT);
  digitalWrite(hw.pins.pinPtt, HIGH);
  if (hw.features.hasHL) {
    pinMode(hw.pins.pinHl, OUTPUT);
    digitalWrite(hw.pins.pinHl, LOW);
  }

  Serial2.begin(9600, SERIAL_8N1, hw.pins.pinRfModuleRxd, hw.pins.pinRfModuleTxd);
  Serial2.setTimeout(10);

  debugSetup();

  squelched = (digitalRead(hw.pins.pinSq) == HIGH);
  setMode(MODE_STOPPED);
  ledSetup();
  sendHello();
  Serial.println("[BOOT] Setup complete!");
  Serial.flush();
  _LOGI("Setup is finished");
}

void doConfig(Config const &config) {

  if (hw.rfModuleType == RF_SA818_UHF) {
    sa818 = sa818_uhf;
  } else {
    sa818 = sa818_vhf;
  }
  if (hw.features.hasHL) {
    digitalWrite(hw.pins.pinHl, config.isHigh ? LOW : HIGH);
  }
  radioModuleStatus = RADIO_MODULE_NOT_FOUND;



  for (int i = 0; i < 3; i++) {

    esp_task_wdt_reset();
    if (sa818.handshake()) {
      radioModuleStatus = RADIO_MODULE_FOUND;

      sa818.volume(hw.volume);
      sa818.filters(false, false, false);
      break;
    }

  }
  uint8_t features = (hw.features.hasHL ? FEATURE_HAS_HL : 0) | (hw.features.hasPhysPTT ? FEATURE_HAS_PHY_PTT : 0);

  sendVersion(FIRMWARE_VER, radioModuleStatus, USB_BUFFER_SIZE, hw.rfModuleType, features);

  esp_task_wdt_reset();
}

void handleCommands(RcvCommand command, uint8_t *params, size_t param_len) {

  switch (command) {
    case COMMAND_HOST_CONFIG:

      if (param_len == sizeof(Config)) {
        Config config;
        memcpy(&config, params, sizeof(Config));
        doConfig(config);
        esp_task_wdt_reset();
      }
      break;
    case COMMAND_HOST_FILTERS:
      if (param_len == sizeof(Filters)) {
        Filters filters;
        memcpy(&filters, params, sizeof(Filters));
        while (!sa818.filters((filters.flags & FILTER_PRE), (filters.flags & FILTER_HIGH), (filters.flags & FILTER_LOW)));
        esp_task_wdt_reset();
      }
      break;
    case COMMAND_HOST_GROUP:
      if (param_len == sizeof(Group)) {
        Group group;
        memcpy(&group, params, sizeof(Group));
        while (!sa818.group(group.bw, group.freq_tx, group.freq_rx, group.ctcss_tx, group.squelch, group.ctcss_rx));
        esp_task_wdt_reset();
        if (mode == MODE_STOPPED) {
          setMode(MODE_RX);
        }
      }
      break;
    case COMMAND_HOST_STOP:
      setMode(MODE_STOPPED);
      esp_task_wdt_reset();
      break;
    case COMMAND_HOST_PTT_DOWN:
      setMode(MODE_TX);
      esp_task_wdt_reset();
      break;
    case COMMAND_HOST_PTT_UP:
      setMode(MODE_RX);
      esp_task_wdt_reset();
      break;
    case COMMAND_HOST_TX_AUDIO:
      if (mode == MODE_TX) {
        processTxAudio(params, param_len);
        esp_task_wdt_reset();
      }
      break;
    case COMMAND_HOST_HL:
      if (param_len == sizeof(HlState)) {
        HlState hl;
        memcpy(&hl, params, sizeof(HlState));
        if (hw.features.hasHL) {
          digitalWrite(hw.pins.pinHl, hl.isHigh ? LOW : HIGH);
        }
        esp_task_wdt_reset();
      }
      break;
    case COMMAND_HOST_RSSI:
      if (param_len == sizeof(RSSIState)) {
        RSSIState rssiState;
        memcpy(&rssiState, params, sizeof(RSSIState));
        rssiState.on ? rssiOn = true : rssiOn = false;
      }
      break;
    case COMMAND_HOST_APRS:


      if (param_len > 0 && param_len <= 512) {
        Serial.printf("[APRS] Received %d byte AX.25 frame for TX\n", param_len);


        while (!sa818.filters(false, false, false));


        endI2SRx();


        txStartTime = millis();
        digitalWrite(hw.pins.pinPtt, LOW);
        mode = MODE_TX;
        _LOGI("MODE_TX (APRS)");


        auto config = i2sOutput.defaultConfig(TX_MODE);
        AudioInfo afskInfo(AFSK_SAMPLE_RATE, 1, 16);
        config.copyFrom(afskInfo);
        config.pin_data = hw.pins.pinAudioOut;
        config.pin_ws = 27;
        config.use_apll = true;
        config.auto_clear = false;
        config.signal_type = PDM;

        if (!i2sOutput.begin(config)) {
          Serial.println("[APRS] ERROR: Failed to start I2S output");
        } else {
          Serial.println("[APRS] I2S output started");
        }

        i2s_zero_dma_buffer(I2S_NUM_0);


        delay(100);
        esp_task_wdt_reset();


        transmitAprsPacket(i2sOutput, params, param_len);


        pinMode(hw.pins.pinAudioOut, INPUT);
        i2sOutput.end();


        digitalWrite(hw.pins.pinPtt, HIGH);
        mode = MODE_RX;
        initI2SRx();
        _LOGI("MODE_RX (APRS complete)");
        esp_task_wdt_reset();
      }
      break;
  }
}

void rssiLoop() {
  if (rssiOn && mode == MODE_RX) {
    EVERY_N_MILLISECONDS(RSSI_REPORT_INTERVAL_MS) {



      Serial2.println("RSSI?");
      String rssiResponse = Serial2.readString();
      if (rssiResponse.length() > 7) {
        String rssiStr = rssiResponse.substring(5);
        int rssiInt = rssiStr.toInt();
        if (rssiInt >= 0 && rssiInt <= 255) {
          sendRssi((uint8_t)rssiInt);
        }
      }
    }
    END_EVERY_N_MILLISECONDS();
  }
}


void transportLoop() {
#if BLE_ONLY_MODE

  if (bleTransport.isConnected()) {
    if (activeTransport != &bleTransport) {
      activeTransport = &bleTransport;
      Serial.println("[TRANSPORT] BLE connected - sending HELLO");
      sendHello();
      esp_task_wdt_reset();
      Serial.println("[TRANSPORT] HELLO sent");
    }
  } else if (activeTransport == &bleTransport) {

    Serial.println("[TRANSPORT] BLE disconnected");
    activeTransport = nullptr;
    if (mode != MODE_STOPPED) {
      setMode(MODE_STOPPED);
    }
  }
#else

  if (usbTransport.isConnected()) {
    if (activeTransport != &usbTransport) {
      activeTransport = &usbTransport;
      _LOGI("Switched to USB transport");

      sendHello();
      esp_task_wdt_reset();
    }
  }

  else if (bleTransport.isConnected()) {
    if (activeTransport != &bleTransport) {
      activeTransport = &bleTransport;
      _LOGI("Switched to BLE transport");

      sendHello();
      esp_task_wdt_reset();
    }
  }

  else if (activeTransport != nullptr && !activeTransport->isConnected()) {

    if (mode != MODE_STOPPED) {
      setMode(MODE_STOPPED);
    }
  }
#endif
}

void loop() {
  squelched = squelchDebounce.debounce((digitalRead(hw.pins.pinSq) == HIGH));
  debugLoop();
  ledLoop();
  buttonsLoop();
  transportLoop();
  protocolLoop();
  rxAudioLoop();
  txAudioLoop();
  rssiLoop();


  esp_task_wdt_reset();
}