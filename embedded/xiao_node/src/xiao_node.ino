#include "mesh_protocol.h"
#include <Arduino.h>
#include <Preferences.h>
#include <RadioLib.h>
#include <mbedtls/aes.h>
#include <vector>

// --- LORA CONFIG ---
#define RF_FREQUENCY 868.0
#define LORA_BW 125.0
#define LORA_SF 7
#define LORA_CR 5
#define LORA_SYNC 0x12
#define TX_POWER 14
#define LORA_PREAMBLE 8

// --- PIN DEFINITIONS (Wio B2B Verified) ---
#define PIN_CS 41
#define PIN_DIO1 39
#define PIN_RST 42
#define PIN_BUSY 40
// SPI: SCK=7, MISO=8, MOSI=9

SPIClass runSPI(HSPI);
SX1262 *radio = nullptr;

uint32_t NODE_ID = 0;
Preferences prefs;
volatile bool receivedFlag = false;
volatile bool enableInterrupt = true;
bool repeatingTestMode = false; // Toggle via CMD 0xF3
uint8_t myMaxHops = 5;          // Default Hops

// --- SENSOR CONFIG STRUCTURE (Smart Node) ---
struct SensorConfig {
  uint8_t channel;
  uint8_t type;
  uint8_t pin;
  uint8_t pinModeVal; // 0=In, 1=Out, 2=InPullup
  uint8_t state;      // Actuator Token
  // Change Detection
  uint8_t lastReportedState;
  uint32_t lastReportTime;
};
std::vector<SensorConfig> activeSensors;

// --- TX QUEUE ---
struct TxItem {
  MeshPacket packet;
  size_t packetSize;
  uint32_t lastSent;
  uint8_t retries;
  bool requireAck;
};
std::vector<TxItem> txQueue;
uint16_t currentPacketId = 0;

// --- PACKET HISTORY ---
// --- PACKET HISTORY (With Debounce) ---
struct PacketHistory {
  uint32_t senderId;
  uint16_t packetId;
  uint32_t timestamp;
};

std::vector<PacketHistory> packetHistory;
const size_t MAX_HISTORY = 50;

// --- PROTOTYPES ---
void encryptPayload(uint8_t *in, uint8_t *out, uint8_t len);
void decryptPayload(uint8_t *in, uint8_t *out, uint8_t len);
void setFlag(void);
void processTxQueue();
void sendMeshPacket(uint32_t target, uint8_t type, uint8_t *data, uint8_t len,
                    bool requireAck = true);
void saveConfigs();
void loadConfigs();
void processCommand(uint8_t *payload, uint8_t len);

bool isPacketSeen(uint32_t senderId, uint16_t packetId) {
  uint32_t now = millis();

  // Prune/Check
  for (auto &h : packetHistory) {
    if (h.senderId == senderId && h.packetId == packetId) {
      // Found match. Check debounce (ignore duplicates within 1s)
      if (now - h.timestamp < 1000)
        return true;
      // If > 1s, allow re-processing (update TS)
      h.timestamp = now;
      return true;
    }
  }
  return false;
}

void addToHistory(uint32_t senderId, uint16_t packetId) {
  PacketHistory h = {senderId, packetId, millis()};
  packetHistory.push_back(h);
  if (packetHistory.size() > MAX_HISTORY)
    packetHistory.erase(packetHistory.begin());
}

ICACHE_RAM_ATTR void setFlag(void) {
  if (!enableInterrupt)
    return;
  receivedFlag = true;
}

// --- SETUP ---
void setup() {
  Serial.begin(115200);
  // while (!Serial);
  delay(1000);
  Serial.println("\n\n*** FIRMWARE: BROADCAST_FIX v3 (Force No-ACK) ***\n");

  // INIT LORA
  // ...
  Serial.println("--- XIAO Node START (SMART REPEATER) ---");

  // ID Management
  prefs.begin("node_config", false);
  NODE_ID = prefs.getUInt("node_id", 0);
  if (NODE_ID == 0) {
    uint64_t chipid = ESP.getEfuseMac();
    NODE_ID = (uint32_t)(chipid >> 32);
    prefs.putUInt("node_id", NODE_ID);
  }
  myMaxHops = prefs.getUChar("hops", 5);
  Serial.printf("Node ID: %08X Hops: %d\n", NODE_ID, myMaxHops);

  // Load Sensors
  loadConfigs();
  Serial.printf("Loaded %d Sensors/Actuators\n", activeSensors.size());
  prefs.end();

  // Apply Pin Modes
  for (auto &s : activeSensors) {
    if (s.pinModeVal == 1) {
      pinMode(s.pin, OUTPUT);
      digitalWrite(s.pin, s.state);
    } else if (s.pinModeVal == 2)
      pinMode(s.pin, INPUT_PULLUP);
    else
      pinMode(s.pin, INPUT);
  }

  // Radio Init (Verified B2B)
  runSPI.begin(7, 8, 9, PIN_CS);
  radio = new SX1262(new Module(PIN_CS, PIN_DIO1, PIN_RST, PIN_BUSY, runSPI));
  int state = radio->begin(RF_FREQUENCY, LORA_BW, LORA_SF, LORA_CR, LORA_SYNC,
                           TX_POWER, LORA_PREAMBLE);

  if (state == RADIOLIB_ERR_NONE) {
    Serial.println("Radio Init Success!");
  } else {
    Serial.printf("Radio Fail: %d\n", state);
    while (true) {
      delay(1000);
      Serial.print(".");
    }
  }

  radio->setDio1Action(setFlag);
  radio->startReceive();
}

// --- LOOP ---
void loop() {
  processTxQueue();

  // 1. RX Handling
  if (receivedFlag) {
    enableInterrupt = false;
    receivedFlag = false;
    uint8_t data[256];
    int state = radio->readData(data, radio->getPacketLength());

    if (state == RADIOLIB_ERR_NONE) {
      MeshPacket *packet = (MeshPacket *)data;

      // --- SELF-ECHO FILTER (CRITICAL) ---
      if (packet->header.senderId == NODE_ID) {
        // Silently ignore own echoes
        enableInterrupt = true;
        radio->startReceive();
        return;
      }

      // --- TEST MODE FILTER ---
      bool isRepeated = (packet->header.type & 0x80) != 0;
      packet->header.type &= 0x7F; // Clean

      // --- TEST MODE FILTER FIX ---
      bool isForMe = (packet->header.targetId == NODE_ID ||
                      packet->header.targetId == 0xFFFFFFFF);

      // Only drop if it's NOT repeated AND NOT for me (allow commands/unicast
      // to pass)
      if (repeatingTestMode && !isRepeated && !isForMe) {
        // Serial.printf("[TEST] Seen Direct Packet ID:%d (Allowed for Mesh)\n",
        // packet->header.packetId); enableInterrupt = true;
        // radio->startReceive();
        // return; // FIX: Don't return! Forward it.
      }

      if (!isPacketSeen(packet->header.senderId, packet->header.packetId)) {
        addToHistory(packet->header.senderId, packet->header.packetId);
        int rssi = radio->getRSSI();
        // Serial.printf("[RX] ID:%d Hop:%d RSSI:%d from %08X\n",
        //               packet->header.packetId, packet->header.hopCount, rssi,
        //               packet->header.senderId);

        // bool isForMe = (packet->header.targetId == NODE_ID ||
        //                 packet->header.targetId == 0xFFFFFFFF);
        // FIX: Variable already declared above. Reuse it.
        // Serial.printf("[DEBUG] PktID:%d Target:%08X MyID:%08X IsForMe:%d\n",
        //               packet->header.packetId, packet->header.targetId,
        //               NODE_ID, isForMe);

        // A. REPEATER LOGIC
        if (!isForMe && packet->header.hopCount > 0) {
          Serial.printf("[FWD] Forwarding ID:%d\n", packet->header.packetId);
          TxItem item;
          memcpy(&item.packet, packet, sizeof(MeshPacket));
          item.packet.header.hopCount--;
          item.packet.header.type |= 0x80; // MARK REPEATED
          item.packetSize = sizeof(MeshHeader) + packet->header.payloadLen;
          item.retries = 0;
          item.requireAck = false;
          // FIX: Delay Repeater to allow Gateway ACK to arrive first! (Avoid
          // Collision)
          item.lastSent = millis() + 200 + (esp_random() % 200);
          txQueue.push_back(item);
        }

        // B. LOCAL LOGIC
        if (isForMe) {
          if (packet->header.type == TYPE_CMD) {
            uint8_t dec[240];
            decryptPayload(packet->payload, dec, packet->header.payloadLen);
            processCommand(dec, packet->header.payloadLen);
          } else if (packet->header.type == TYPE_ACK) {
            Serial.printf("[ACK] Received for Msg %d\n",
                          packet->header.packetId);
            if (!txQueue.empty()) {
              if (txQueue.front().packet.header.packetId ==
                  packet->header.packetId) {
                // Serial.println("[ACK] Confirmed. Stop Retrying.");
                txQueue.erase(txQueue.begin());
              }
            }
          }
        }
      }
    }
    enableInterrupt = true;
    radio->startReceive();
  }

  // 2. Sensor/Actuator Check (Smart Node Logic)
  static uint32_t lastPoll = 0;
  static size_t sensIdx = 0;
  if (millis() - lastPoll > 1000 && !activeSensors.empty()) {
    lastPoll = millis();
    if (sensIdx >= activeSensors.size())
      sensIdx = 0;
    auto &s = activeSensors[sensIdx];

    uint8_t payload[8];
    uint8_t len = 0;

    if (s.type == 0x02) { // GPIO_OUT (Actuator)
      // Check for state usage or keep-alive (HB logic)
      // For simplicity, act like Heltec: Report on Change or Timeout
      uint8_t val =
          s.state; // Actuators use internal state as truth? Or read pin?
      // Better to read pin for verification
      // BUT digitalWrite does not guarantee read back on some platforms.
      // We trust s.state for logic.

      bool dirty = (s.state != s.lastReportedState);
      if (millis() - s.lastReportTime > 60000)
        dirty = true;

      if (dirty) {
        payload[0] = s.channel;
        payload[1] = 0x02; // Type
        payload[2] = s.state;
        len = 3;
        s.lastReportedState = s.state;
        s.lastReportTime = millis();
        Serial.printf("[REPORT] Ch%d State %d\n", s.channel, s.state);
      }
    }

    if (len > 0) {
      sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, payload, len);
    }
    sensIdx++;
  }

  // 3. Heartbeat (System)
  static uint32_t lastHB = 0;
  if (millis() - lastHB > 60000) { // 60s HB (Reduced spam)
    lastHB = millis();
    // Serial.println("[HB] System Alive"); // Optional: Silence completely
  }

  // 4. Repeating Test Mode (Generator) - FIX: Use BROADCAST to avoid ACK
  // Deadlock
  static uint32_t lastTestTime = 0;
  static uint8_t testSeq = 0;
  if (repeatingTestMode && millis() - lastTestTime > 2000) {
    lastTestTime = millis();
    testSeq++;
    char payloadStr[32];
    sprintf(payloadStr, "TestMsg %d", testSeq);
    // Use Broadcast (0xFFFFFFFF) so we don't demand ACKs and cause jams
    sendMeshPacket(0xFFFFFFFF, TYPE_DATA, (uint8_t *)payloadStr,
                   strlen(payloadStr) + 1, false);
  }
}

// --- HELPERS ---
void sendMeshPacket(uint32_t target, uint8_t type, uint8_t *data, uint8_t len,
                    bool requireAck) {
  // FAILS AFE: Never request ACK for Broadcast
  if (target == 0xFFFFFFFF) {
    requireAck = false;
  }

  TxItem item;
  item.packet.header.type = type;
  item.packet.header.senderId = NODE_ID;
  item.packet.header.targetId = target;
  item.packet.header.packetId = ++currentPacketId;
  item.packet.header.hopCount = myMaxHops; // Dynamic Hops
  item.packet.header.payloadLen = len;
  item.packet.header.iv = millis();
  item.requireAck = requireAck;

  encryptPayload(data, item.packet.payload, len);

  uint8_t padded = (len % 16 == 0) ? len : ((len / 16) + 1) * 16;
  item.packetSize = sizeof(MeshHeader) + padded;
  item.lastSent = 0;
  item.retries = 0;

  txQueue.push_back(item);
  Serial.printf("[TX-Q] Enqueue Msg %d\n", item.packet.header.packetId);
}

void processCommand(uint8_t *payload, uint8_t len) {
  if (len < 1)
    return;
  uint8_t cmd = payload[0];

  // 0xF1: CONFIG
  if (cmd == 0xF1 && len >= 5) {
    SensorConfig s;
    s.channel = payload[1];
    s.type = payload[2];
    s.pin = payload[3];
    s.pinModeVal = payload[4];
    s.state = 0;
    s.lastReportedState = 0xFF;
    s.lastReportTime = 0;

    // Remove old if exists
    for (auto it = activeSensors.begin(); it != activeSensors.end();) {
      if (it->channel == s.channel)
        it = activeSensors.erase(it);
      else
        ++it;
    }

    if (s.type != 0) { // 0 = Delete
      activeSensors.push_back(s);
      if (s.pinModeVal == 1)
        pinMode(s.pin, OUTPUT);
      else if (s.pinModeVal == 2)
        pinMode(s.pin, INPUT_PULLUP);
      else
        pinMode(s.pin, INPUT);
    }

    prefs.begin("node_config", false);
    saveConfigs();
    prefs.end();

    // ASK (Ack)
    uint8_t ack[3] = {s.channel, 0xF1, 0x01};
    sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, ack, 3);
    Serial.printf("[CMD] Configured Ch%d Pin%d\n", s.channel, s.pin);
  }
  // 0xF2: SET ACTUATOR
  else if (cmd == 0xF2 && len >= 3) {
    uint8_t ch = payload[1];
    uint8_t val = payload[2];
    for (auto &s : activeSensors) {
      if (s.pinModeVal == 1) { // Must be Output
        Serial.printf("Pin: %d\n", s.pin);
        digitalWrite(s.pin, val);
        delay(10); // Latch time

        int verifiedState = digitalRead(s.pin);
        uint8_t finalStatus = (verifiedState == val) ? verifiedState : 0xFF;

        if (finalStatus == 0xFF)
          Serial.println("ERR: Verification Failed!");
        else
          Serial.printf("[CMD] Verified: %d. ACK Sent.\n", verifiedState);

        uint8_t ack[3] = {ch, 0x02, finalStatus};
        delay(15); // Allow Gateway RX Turnaround
        sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, ack, 3);
      }

      // Trigger save eventually? For now purely volatile state to save NVS
      // cycles.
    }
  }
  // 0xF3: SYSTEM CONFIG (Repeating Test Mode / HOPS)
  else if (cmd == 0xF3 && len >= 3) {
    uint8_t subCmd = payload[1];
    uint8_t val = payload[2];

    if (subCmd == 0x00) { // Repeater Test Mode
      if (val == 0x01) {
        repeatingTestMode = true;
        digitalWrite(21, LOW);
        delay(200);
        digitalWrite(21, HIGH);
      } else {
        repeatingTestMode = false;
        txQueue.clear();
        digitalWrite(21, LOW);
        delay(50);
        digitalWrite(21, HIGH);
      }
    } else if (subCmd == 0x01) { // Set Hops
      if (val > 0 && val <= 10) {
        myMaxHops = val;
        prefs.begin("node_config", false);
        prefs.putUChar("hops", myMaxHops);
        prefs.end();
        Serial.printf("[CMD] Max Hops Updated to: %d\n", myMaxHops);
      }
    }

    // ACK with [SUB, F3, Val]
    delay(15);
    uint8_t ack[3] = {subCmd, 0xF3, val};
    sendMeshPacket(GATEWAY_ADDR, TYPE_DATA, ack, 3);
  } // End of 0xF3 handler
} // End of processCommand

void processTxQueue() {
  if (txQueue.empty())
    return;
  TxItem &item = txQueue.front();

  // Backoff / Retries
  if (millis() < item.lastSent)
    return;

  // FIX: Reduce Retries from 5 to 2 to prevent Jamming
  if (item.retries > 2) {
    txQueue.erase(txQueue.begin());
    return;
  }

  // --- LBT (Listen Before Talk) ---
  // FIX: Use false to get INSTANT RSSI (Noise Floor), not Last Packet RSSI!
  int16_t rssi = radio->getRSSI(false);
  // Threshold -85dBm: If signal is stronger, channel is busy
  if (rssi > -85 && rssi != 0) {
    Serial.printf("[LBT] Channel Busy (RSSI %d). Waiting...\n", rssi);
    // Backoff: Wait 10-50ms
    item.lastSent = millis() + (esp_random() % 40) + 10;
    return;
  }

  // Channel Clear -> Transmit
  radio->clearDio1Action();
  radio->transmit((uint8_t *)&item.packet, item.packetSize);

  Serial.printf("[TX] Sent Msg %d (Try %d)\n", item.packet.header.packetId,
                item.retries + 1);

  // FIX: MUST RESTORE RX MODE AFTER TX!
  radio->setDio1Action(setFlag);
  radio->startReceive();

  if (!item.requireAck) {
    txQueue.erase(txQueue.begin());
  } else {
    item.retries++;
    // AGGRESSIVE: 750ms + Random(500ms) - Faster than Heltec but safe-ish
    item.lastSent = millis() + 750 + (esp_random() % 500);
  }

  radio->setDio1Action(setFlag);
  radio->startReceive();
}

void saveConfigs() {
  prefs.putInt("s_count", activeSensors.size());
  for (int i = 0; i < activeSensors.size(); i++) {
    char key[16];
    sprintf(key, "s_%d_ch", i);
    prefs.putInt(key, activeSensors[i].channel);
    sprintf(key, "s_%d_type", i);
    prefs.putInt(key, activeSensors[i].type);
    sprintf(key, "s_%d_pin", i);
    prefs.putInt(key, activeSensors[i].pin);
    sprintf(key, "s_%d_mode", i);
    prefs.putInt(key, activeSensors[i].pinModeVal);
    sprintf(key, "s_%d_state", i);
    prefs.putInt(key, activeSensors[i].state);
  }
}

void loadConfigs() {
  activeSensors.clear();
  int count = prefs.getInt("s_count", 0);
  for (int i = 0; i < count; i++) {
    SensorConfig s;
    char key[16];
    sprintf(key, "s_%d_ch", i);
    s.channel = prefs.getInt(key);
    sprintf(key, "s_%d_type", i);
    s.type = prefs.getInt(key);
    sprintf(key, "s_%d_pin", i);
    s.pin = prefs.getInt(key);
    sprintf(key, "s_%d_mode", i);
    s.pinModeVal = prefs.getInt(key);
    sprintf(key, "s_%d_state", i);
    s.state = prefs.getInt(key);
    s.lastReportedState = 0xFF;
    s.lastReportTime = 0;
    activeSensors.push_back(s);
  }
}

// ENCRYPTION (Same as Heltec)
void encryptPayload(uint8_t *in, uint8_t *out, uint8_t len) {
  uint8_t AES_KEY[16] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_enc(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    uint8_t blk[16] = {0};
    int cp = (len - i < 16) ? (len - i) : 16;
    memcpy(blk, in + i, cp);
    mbedtls_aes_crypt_ecb(&aes, MBEDTLS_AES_ENCRYPT, blk, out + i);
  }
  mbedtls_aes_free(&aes);
}

void decryptPayload(uint8_t *in, uint8_t *out, uint8_t len) {
  uint8_t AES_KEY[16] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};
  mbedtls_aes_context aes;
  mbedtls_aes_init(&aes);
  mbedtls_aes_setkey_dec(&aes, AES_KEY, 128);
  for (int i = 0; i < len; i += 16) {
    mbedtls_aes_crypt_ecb(&aes, MBEDTLS_AES_DECRYPT, in + i, out + i);
  }
  mbedtls_aes_free(&aes);
}
