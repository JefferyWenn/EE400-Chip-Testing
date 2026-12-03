// Glove Bluetooth bridge for the ESP32-WROOM-32E.
// The FPGA re-sends everything the chip prints on its UART, at 115200 baud, to GPIO16.
// This sketch passes those bytes to the PC over Bluetooth, unchanged.
//
//   USE_BLE 0 (default): Bluetooth Classic. Pair "Zeroscatter-Glove" on the PC;
//                        it shows up as a COM port. Run: python glove_viewer.py --port COMx
//   USE_BLE 1:           BLE (Nordic UART service). Run: python glove_viewer.py --ble
//
// Wiring: DE1-SoC JP2 pin 15 -> ESP32 GPIO16.  ESP32 GND -> a test board GND pin.
// Power:  the ESP32's USB cable from the PC.

#define USE_BLE 0

#include <Arduino.h>

const int   RX_PIN = 16;            // from the FPGA
const int   TX_PIN = 17;            // not used
const char *NAME   = "Zeroscatter-Glove";

#if USE_BLE
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>

// Nordic UART service: the PC subscribes to TX and gets the bytes as notifications
#define NUS_SERVICE "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
#define NUS_RX      "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
#define NUS_TX      "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"

BLECharacteristic *txChar;
bool connected = false;

class ServerEvents : public BLEServerCallbacks {
    void onConnect(BLEServer *s) { connected = true; }
    void onDisconnect(BLEServer *s) { connected = false; s->startAdvertising(); }
};

void btBegin() {
    BLEDevice::init(NAME);
    BLEServer *server = BLEDevice::createServer();
    server->setCallbacks(new ServerEvents());
    BLEService *svc = server->createService(NUS_SERVICE);
    txChar = svc->createCharacteristic(NUS_TX, BLECharacteristic::PROPERTY_NOTIFY);
    txChar->addDescriptor(new BLE2902());
    svc->createCharacteristic(NUS_RX, BLECharacteristic::PROPERTY_WRITE);
    svc->start();
    server->getAdvertising()->addServiceUUID(NUS_SERVICE);
    server->getAdvertising()->start();
}

// 20 bytes per notification works with every PC; a short pause keeps the radio queue from overflowing
void btSend(uint8_t *buf, size_t n) {
    if (!connected) return;
    for (size_t i = 0; i < n; i += 20) {
        size_t k = (n - i < 20) ? n - i : 20;
        txChar->setValue(buf + i, k);
        txChar->notify();
        delay(1);
    }
}
#else
#include "BluetoothSerial.h"
BluetoothSerial bt;
void btBegin() { bt.begin(NAME); }
void btSend(uint8_t *buf, size_t n) { if (bt.hasClient()) bt.write(buf, n); }
#endif

void setup() {
    Serial.begin(115200);                                   // USB: status messages
    Serial2.setRxBufferSize(4096);                          // must come before begin()
    Serial2.begin(115200, SERIAL_8N1, RX_PIN, TX_PIN);      // from the FPGA
    btBegin();
    Serial.println("Glove bridge ready. Bluetooth name: Zeroscatter-Glove");
}

void loop() {
    static uint8_t  buf[256];
    static uint32_t total = 0, last_ms = 0;

    size_t n = Serial2.available();
    if (n) {
        if (n > sizeof(buf)) n = sizeof(buf);
        n = Serial2.readBytes(buf, n);
        btSend(buf, n);
        total += n;
    }

    // once a second, say on USB how many bytes came from the FPGA (0 = check the GPIO16 wire)
    if (millis() - last_ms >= 1000) {
        last_ms = millis();
        Serial.printf("bytes from FPGA so far: %lu\n", (unsigned long)total);
    }
}
